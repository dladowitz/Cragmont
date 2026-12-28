require "test_helper"
require_relative "../../support/paypal_payout_test_helper"

class Admin::CampsitePayoutsTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper
  include PaypalPayoutTestHelper

  setup do
    @trip = trips(:yosemite)
    @site = campsites(:yosemite_a)
    @recipient = users(:alex)
    @finance = assign_role(users(:sam), :finance_admin)
    @site.update!(registered_by: @recipient, registration_fee: "84.25")
    @destination = @recipient.create_payout_destination!(wallet: "paypal", identifier: "wallet-private@example.com", confirmed_at: Time.current)
    log_in_as(@finance)
  end

  test "campsite wallet links recheck access, account, request and payout status even for legacy destinations" do
    path = admin_campsite_payment_link_path(@site)
    get path, as: :json
    assert_response :conflict
    headers = { "X-Reimbursement-Version" => @site.reload.payment_link_version }
    get path, headers: headers, as: :json
    assert_response :success
    assert_equal({ "legacyPaypal" => true }, response.parsed_body)
    assert_includes response.headers["Cache-Control"], "no-store"
    log_in_as @recipient
    get path, headers: headers, as: :json
    assert_response :forbidden
    log_in_as @finance
    @destination.update!(wallet: "venmo", venmo_recipient_type: "EMAIL", identifier: "legacy@example.com")
    get path, headers: headers, as: :json
    assert_response :conflict
    headers["X-Reimbursement-Version"] = @site.reload.payment_link_version
    get path, headers: headers, as: :json
    assert_response :success
    assert_empty response.parsed_body
    @site.registered_by.payout_destination.confirmed_at = nil
    assert_nil @site.payment_link_version
    @site.reload
    record = linked_request
    headers["X-Reimbursement-Version"] = @site.reload.payment_link_version
    assert_predicate headers["X-Reimbursement-Version"], :present?
    @site.update!(registration_fee: "85")
    assert_nil @site.reload.payment_link_version
    @site.update!(registration_fee: "84.25")
    record.update!(field_confirmations: {})
    assert_nil @site.reload.payment_link_version
    record.update!(field_confirmations: ReimbursementRequest::REVIEW_FIELDS.index_with { @finance.id })
    headers["X-Reimbursement-Version"] = @site.reload.payment_link_version
    attempt = @site.create_campsite_reimbursement!.attempts.create!(source: "paypal", method: "venmo",
      status: "processing", amount_cents: 8425, trip_name: "Reservation", site_label: "A12")
    %w[processing succeeded].each do |status|
      attempt.update!(status: status, completed_at: Time.current) if status == "succeeded"
      get path, headers: headers, as: :json
      assert_response :conflict
      get admin_campsite_reimbursements_path(filters: "1", reimbursement_status: [ "all" ])
      assert_select "#campsite-reimbursement-#{@site.id} .finance-payment", count: 0
    end
  end

  test "a receipt-only member edit invalidates old denial and payout forms without a checklist" do
    expense = @recipient.reimbursement_requests.create!(request_type: "club_expense", expense_date: "2026-06-30",
      description: "Club dinner", fees_paid: "65.37")
    with_paypal_env do
      get edit_admin_reimbursement_request_path(expense)
      old_version = css_select("input[name=version]").first["value"]
      get review_payout_admin_reimbursement_request_path(expense)
      old_token = css_select("input[name=payout_review_token]").first["value"]
      log_in_as(@recipient)
      patch reimbursement_path(expense), params: { version: expense.review_version, reimbursement_request: {
        receipt_uploads: [ Rack::Test::UploadedFile.new(Rails.root.join("public/icon.png"), "image/png") ]
      } }
      assert_redirected_to reimbursements_path
      assert_empty expense.reload.field_confirmations
      assert_nil expense.last_confirmed_by
      assert expense.receipts.attached?

      log_in_as(@finance)
      assert_no_difference "CampsiteReimbursementAttempt.count" do
        get review_payout_admin_reimbursement_request_path(expense)
        assert_response :success
        assert expense.ready_for_payment?
        assert_not_equal old_version, expense.review_version
        patch admin_reimbursement_request_path(expense), params: { version: old_version,
          reimbursement_request: { fees_paid: "50" } }
        assert_equal 6537, expense.reload.registration_fee_cents
        patch deny_admin_reimbursement_request_path(expense), params: { version: old_version, denial_reason: "Outdated" }
        assert expense.reload.pending?
        post send_payout_admin_reimbursement_request_path(expense), params: { payout_review_token: old_token }
        assert_match(/changed/, flash[:alert])
      end
    end
  end

  test "the payment lock blocks stale member edits throughout an unresolved payout" do
    expense = @recipient.reimbursement_requests.create!(request_type: "club_expense", expense_date: "2026-06-30",
      description: "Club dinner", fees_paid: "65.37")
    version = expense.review_version
    payment = CampsiteReimbursementPayment.new(expense, @finance)
    attempt = with_paypal_env { payment.queue!(payment.review.last) }
    log_in_as(@recipient)
    CampsiteReimbursementAttempt::ACTIVE_STATUSES.each do |status|
      attempt.update!(status: status)
      get reimbursement_path(expense)
      assert_select "a[href=?]", edit_reimbursement_path(expense), count: 0
      assert_select "p", text: /Payment in progress/
      get edit_reimbursement_path(expense)
      assert_redirected_to reimbursements_path
      patch reimbursement_path(expense), params: { version: version, reimbursement_request: { fees_paid: "100" } }
      assert_redirected_to reimbursements_path
      assert_equal 6537, expense.reload.registration_fee_cents
      assert_empty expense.field_confirmations
      assert_equal status, attempt.reload.status
      patch withdraw_reimbursement_path(expense), params: { version: expense.review_version }
      assert_redirected_to reimbursements_path
      assert expense.reload.pending?
    end
    attempt.update!(status: "failed")
    get edit_reimbursement_path(expense)
    assert_response :success
    patch reimbursement_path(expense), params: { version: expense.reload.review_version, reimbursement_request: { fees_paid: "100" } }
    assert_equal 10_000, expense.reload.registration_fee_cents
    assert expense.ready_for_payment?
    assert_equal 6537, attempt.reload.amount_cents
  end

  test "withdrawal blocks review, denial, linking and stale payout actions while retaining failed payment history" do
    record = @recipient.reimbursement_requests.create!(campground: campgrounds(:hidden_valley),
      arrival_date: @trip.start_date, checkout_date: @trip.end_date, fees_paid: "65.37", campsite_number: "XYZ")
    @finance.roles = [ roles(:platform_admin) ]
    record.update!(field_confirmations: record.review_fields.index_with { @finance.id })
    payment = CampsiteReimbursementPayment.new(record, @finance)
    with_paypal_env do
      attempt = payment.queue!(payment.review.last)
      attempt.update!(status: "failed")
      get review_payout_admin_reimbursement_request_path(record)
      token = css_select("input[name=payout_review_token]").first["value"]
      version = record.reload.review_version
      log_in_as(@recipient)
      patch withdraw_reimbursement_path(record), params: { version: version }
      assert record.reload.withdrawn?
      assert_equal attempt, record.reimbursement_attempt

      log_in_as(@finance)
      get admin_reimbursement_requests_path
      assert_select "tr#reimbursement_request_#{record.id}", count: 0
      get admin_reimbursement_requests_path(status: "withdrawn")
      assert_select "td[data-label=Status]", text: "Withdrawn"
      assert_select "a", text: "View details"
      get edit_admin_reimbursement_request_path(record)
      assert_select "button", text: "Reimbursement Details"
      assert_select "a,button", text: /Review & Send|Add to trip|Deny Reimbursement/, count: 0
      get edit_admin_reimbursement_request_path(record)
      assert_select ".reimbursement-details dd", text: "Withdrawn"
      assert_select ".reimbursement-details dd", text: "$65.37"
      assert_select "input[type=submit]", count: 0

      assert_no_difference [ "Campsite.count", "CampsiteReimbursementAttempt.count" ] do
        [ version, record.review_version ].each do |current|
          patch admin_reimbursement_request_path(record), params: { version: current, reimbursement_request: { fees_paid: "1" } }
          patch deny_admin_reimbursement_request_path(record), params: { version: current, denial_reason: "Already paid" }
          post admin_reimbursement_request_campsite_path(record), params: { version: current,
            campsite: { trip_id: @trip.id, participant_capacity: 6, car_capacity: 2, site_number: "XYZ" } }
        end
        get review_payout_admin_reimbursement_request_path(record)
        assert_redirected_to admin_reimbursement_requests_path
        post send_payout_admin_reimbursement_request_path(record), params: { payout_review_token: token }
        assert_redirected_to admin_reimbursement_requests_path
        assert_raises(CampsiteReimbursementPayment::Unavailable) do
          payment.record_manual!(sender_id: @finance.id, method: "other", date: Date.current.iso8601, notes: nil, reference: nil)
        end
      end
      assert_equal 6537, record.reload.registration_fee_cents
      assert record.withdrawn?
      assert_equal "failed", attempt.reload.status
    end
  end

  test "an expense cannot be paid until the requester has a confirmed destination" do
    @destination.destroy!
    expense = @recipient.reimbursement_requests.create!(request_type: "club_expense", expense_date: "2026-06-30",
      description: "Club dinner", fees_paid: "65.37")
    with_paypal_env do
      assert_no_difference "CampsiteReimbursementAttempt.count" do
        get review_payout_admin_reimbursement_request_path(expense)
        assert_redirected_to admin_reimbursement_requests_path
        assert_match(/confirm a reimbursement account/, flash[:alert])
        post send_payout_admin_reimbursement_request_path(expense), params: { payout_review_token: "forged" }
        assert_redirected_to admin_reimbursement_requests_path
      end
      assert expense.reload.pending?
    end
  end

  test "disabled payouts and closed club expenses block a previously valid final review" do
    assert_no_difference "CampsiteReimbursementAttempt.count" do
      %w[withdrawn denied].each do |status|
        expense = @recipient.reimbursement_requests.create!(request_type: "club_expense", expense_date: "2026-06-30",
          description: "Club dinner", fees_paid: "65.37", created_at: 3.months.ago)
        review = review_payout_admin_reimbursement_request_path(expense)
        send_request = send_payout_admin_reimbursement_request_path(expense)
        with_paypal_env { get review }
        assert_response :success
        token = css_select("input[name=payout_review_token]").first["value"]
        with_paypal_env(PAYPAL_PAYOUTS_ENABLED: "false") do
          post send_request, params: { payout_review_token: token }
          assert_equal "Automated payouts are unavailable.", flash[:alert]
        end
        if status == "withdrawn"
          log_in_as(@recipient)
          patch withdraw_reimbursement_path(expense), params: { version: expense.review_version }
          log_in_as(@finance)
        else
          patch deny_admin_reimbursement_request_path(expense), params: { version: expense.review_version, denial_reason: "Duplicate" }
        end
        assert_equal status, expense.reload.status
        assert_not expense.ready_for_payment?
        with_paypal_env do
          get review
          assert_redirected_to admin_reimbursement_requests_path
          post send_request, params: { payout_review_token: token }
          assert_equal "Only pending club expenses can be reimbursed.", flash[:alert]
          get admin_reimbursement_requests_path(status: status)
          assert_select "a", text: "View details"
          assert_select "a, button", text: "Review & Send Reimbursement", count: 0
        end
        assert_empty expense.reload.field_confirmations
      end
    end
  end

  test "finance can go straight to final review for a club expense and the ledger retains the original details" do
    expense = @recipient.reimbursement_requests.create!(request_type: "club_expense", expense_date: "2026-06-30",
      description: "Summer party supplies", paid_to: "Summit Market", fees_paid: "65.37")
    review = review_payout_admin_reimbursement_request_path(expense)
    send_request = send_payout_admin_reimbursement_request_path(expense)
    with_paypal_env do
      assert_no_difference "CampsiteReimbursementAttempt.count" do
        post send_request, params: { payout_review_token: "forged" }
        get review
        assert_response :success
      end
      assert_empty expense.reload.field_confirmations
      assert_nil expense.last_confirmed_by
      assert_select "dd", text: expense.description
      assert_select "dd", text: "Summit Market"
      assert_select "dt", text: "Reimbursement recipient"
      assert_select "dd", text: @recipient.full_name
      assert_select "dd", text: "June 30, 2026"
      assert_select "dd", text: @destination.identifier
      assert_select "dt", text: /Trip|Campsite|Reservation/, count: 0
      assert_select "input[type=submit][value='Send $65.37']"
      stale = css_select("input[name=payout_review_token]").first["value"]
      log_in_as(@recipient)
      patch reimbursement_path(expense), params: { version: expense.review_version, reimbursement_request: { paid_to: "Valley Market" } }
      assert_equal "Valley Market", expense.reload.paid_to
      log_in_as(@finance)
      assert_no_difference "CampsiteReimbursementAttempt.count" do
        post send_request, params: { payout_review_token: stale }
        assert_match(/changed/, flash[:alert])
      end
      get review
      token = css_select("input[name=payout_review_token]").first["value"]
      assert_enqueued_with(job: PaypalPayoutJob) do
        post send_request, params: { payout_review_token: token, amount_cents: 1, recipient_id: @finance.id }
      end
      attempt = expense.reload.reimbursement_attempt
      assert_equal [ 6537, @recipient.id, @destination.identifier, "queued" ],
        [ attempt.amount_cents, attempt.recipient_id, attempt.destination_identifier, attempt.status ]
      assert_nil attempt.site_label
      assert_nil attempt.trip_name
      assert_equal "Valley Market", attempt.expense_paid_to
      assert_equal expense.expense_date, attempt.expense_date
      assert_not expense.reviewable?
      assert_no_difference "CampsiteReimbursementAttempt.count" do
        post send_request, params: { payout_review_token: token }
        patch deny_admin_reimbursement_request_path(expense), params: { version: expense.review_version, denial_reason: "Too late" }
        assert expense.reload.pending?
        attempt.update!(status: "succeeded", completed_at: Time.utc(2026, 7, 2, 2))
        assert expense.reload.paid?
        assert_not expense.available_for_trip?
        patch admin_reimbursement_request_path(expense), params: { version: expense.review_version,
          reimbursement_request: { description: "Summer social", paid_to: "Corrected name", fees_paid: "71.00" } }
        assert_response :forbidden
        assert_equal [ "Summer party supplies", "Valley Market", 6537 ],
          [ expense.reload.description, expense.paid_to, expense.registration_fee_cents ]
        post send_request, params: { payout_review_token: token }
        get edit_admin_reimbursement_request_path(expense)
        assert_select "button", text: "Reimbursement Details"
        assert_select "dialog p", text: "Summer party supplies"
        get payout_history_admin_reimbursement_request_path(expense),
          headers: { "Turbo-Frame" => ActionView::RecordIdentifier.dom_id(expense, :reimbursement_attempts) }
        assert_select "dd", text: "$65.37"
        assert_select "dd", text: "Valley Market"
        assert_select "dd", text: "Jul 1, 2026"
        assert_select "dt", text: /Site|Registered By/, count: 0
      end
    end
  end

  test "finance can review and pay a confirmed request without a trip exactly once" do
    submission = @recipient.reimbursement_requests.create!(campground: campgrounds(:hidden_valley),
      arrival_date: @site.arrival_date, checkout_date: @site.checkout_date, fees_paid: "60.25")
    filters = { status: "all", page: "1" }
    list = admin_reimbursement_requests_path(filters)
    review = review_payout_admin_reimbursement_request_path(submission, filters)
    send_request = send_payout_admin_reimbursement_request_path(submission, filters)
    with_paypal_env do
      get list
      assert_select "small", text: "Awaiting campsite review"
      get review
      assert_redirected_to list
      submission.update!(field_confirmations: ReimbursementRequest::REVIEW_FIELDS.index_with { @finance.id })
      get list
      assert_select "a[href=?]", edit_admin_reimbursement_request_path(submission, filters), text: "View details to pay or record reimbursement"
      get edit_admin_reimbursement_request_path(submission, filters)
      assert_select "a[href=?]", review, text: "Review & Send Reimbursement"
      get review
      assert_response :success
      assert_select "dt", text: "Reservation"
      assert_select "dd", text: @recipient.full_name
      assert_select "input[type=submit][value='Send $60.25']"
      assert_select "form[action=?]", send_request
      token = css_select("input[name=payout_review_token]").first["value"]
      assert_no_difference "Campsite.count" do
        assert_enqueued_with(job: PaypalPayoutJob) do
          post send_request, params: { payout_review_token: token, amount_cents: 1 }
        end
        assert_redirected_to list
        assert_no_difference "CampsiteReimbursementAttempt.count" do
          post send_request, params: { payout_review_token: token }
        end
      end
      attempt = submission.reload.reimbursement_attempt
      assert_equal [ 6025, @recipient.id, "queued" ], [ attempt.amount_cents, attempt.recipient_id, attempt.status ]
      refute submission.reviewable?
      patch deny_admin_reimbursement_request_path(submission), params: { version: submission.review_version, denial_reason: "Duplicate" }
      assert submission.reload.pending?
      assert submission.available_for_trip?
      attempt.update!(status: "succeeded", completed_at: Time.utc(2026, 6, 16, 1, 30))
      assert submission.reload.paid?
      assert_equal Date.new(2026, 6, 15), submission.reimbursement_date
      assert submission.available_for_trip?
      get edit_admin_reimbursement_request_path(submission, filters)
      assert_select "button", text: "Reimbursement Details"
      get payout_history_admin_reimbursement_request_path(submission),
        headers: { "Turbo-Frame" => ActionView::RecordIdentifier.dom_id(submission, :reimbursement_attempts) }
      assert_select "dd", text: "$60.25"
      attempt.update!(status: "returned")
      assert submission.reload.pending?
    end
  end

  test "the details page shows send controls for both request types only when automated payouts are available" do
    campsite = @recipient.reimbursement_requests.create!(campground: campgrounds(:hidden_valley),
      arrival_date: @site.arrival_date, checkout_date: @site.checkout_date, fees_paid: "84.25")
    expense = @recipient.reimbursement_requests.create!(request_type: "club_expense", expense_date: "2026-06-30",
      description: "Club dinner", fees_paid: "35.40")
    expense.update!(field_confirmations: { "user" => @finance.id })
    list = admin_reimbursement_requests_path
    with_paypal_env(PAYPAL_PAYOUTS_ENABLED: "false") do
      get list
      assert_select "#reimbursement_request_#{campsite.id}", count: 0
      assert_select "small", text: /of 5 confirmed/, count: 0
      assert_select "a", text: "Confirm Campsite Details", count: 0
      assert_select "a", text: "View details to pay or record reimbursement"
      get edit_admin_reimbursement_request_path(expense)
      assert_select "a, button", text: "Review & Send Reimbursement", count: 0
      assert_select ".disabled-tooltip", count: 0
      assert_select ".finance-secondary-actions > div + button[disabled][type=button]:not([data-action])", text: "Automated payouts are unavailable.", count: 1
      get review_payout_admin_reimbursement_request_path(expense)
      assert_redirected_to list
      assert_equal "Automated payouts are unavailable.", flash[:alert]
    end
    with_paypal_env do
      get list
      assert_select ".disabled-tooltip button[disabled]", text: "Review & Send Reimbursement", count: 0
      assert_select "tr#reimbursement_request_#{expense.id} a", text: "View details to pay or record reimbursement"
      get edit_admin_reimbursement_request_path(campsite)
      assert_select "a, button", text: "Review & Send Reimbursement", count: 0
      get edit_admin_reimbursement_request_path(expense)
      assert_select "a", text: "Review & Send Reimbursement"
      get review_payout_admin_reimbursement_request_path(expense)
      assert_response :success
      assert_equal({ "user" => @finance.id }, expense.reload.field_confirmations)
    end

    campsite.update!(field_confirmations: campsite.review_fields.index_with { @finance.id })
    [ expense, campsite ].each do |record|
      with_paypal_env do
        get edit_admin_reimbursement_request_path(record)
        assert_select "a", text: "Review & Send Reimbursement", count: 1
        assert_select "button, small", text: "Automated payouts are unavailable.", count: 0
      end
      with_paypal_env(PAYPAL_PAYOUTS_ENABLED: "false") do
        get edit_admin_reimbursement_request_path(record)
        assert_select "a, button", text: "Review & Send Reimbursement", count: 0
        assert_select ".finance-secondary-actions > div + button[disabled][type=button]:not([data-action])", text: "Automated payouts are unavailable.", count: 1
        assert_select ".finance-secondary-actions > div > button", text: "Deny Reimbursement"
        assert_select "small", text: "Automated payouts are unavailable.", count: 0
      end
    end
  end

  test "request details open the existing payout review and preserves list filters" do
    request = @recipient.reimbursement_requests.create!(campground: campgrounds(:hidden_valley), campsite: @site,
      arrival_date: @site.arrival_date, checkout_date: @site.checkout_date, fees_paid: "84.25")
    filters = { status: "all", page: "1" }
    list = admin_reimbursement_requests_path(filters)
    origin = filters.merge(return_to: "reimbursement_requests")
    with_paypal_env do
      get list
      assert_select "a", text: "Review & Send Reimbursement", count: 0
      assert_select "small", text: "Awaiting campsite review"
      checks = ReimbursementRequest::REVIEW_FIELDS.index_with { @finance.id }
      request.update!(field_confirmations: checks.except("fees_paid"))
      get list
      assert_select "small", text: "Awaiting campsite review"
      assert_select "a", text: "Review & Send Reimbursement", count: 0
      path = review_registration_payout_admin_trip_campsite_path(@trip, @site, origin)
      get path
      assert_redirected_to list
      request.update!(field_confirmations: checks)
      get edit_admin_reimbursement_request_path(request, filters)
      assert_select "button[disabled]", text: "Review & Send Reimbursement", count: 0
      assert_select "a[href=?]", path, text: "Review & Send Reimbursement"
      assert_no_difference "CampsiteReimbursementAttempt.count" do
        get path
        assert_response :success
        assert_select "h2", text: "Confirm reimbursement"
        assert_select "a[href=?]", list, text: "Cancel"
        assert_select "input[type=submit][value='Send $84.25']"
        origin.each { |key, value| assert_select "input[name=?][value=?]", key.to_s, value }
      end
      token = css_select("input[name=payout_review_token]").first["value"]
      assert_enqueued_with(job: PaypalPayoutJob) { post send_path, params: origin.merge(payout_review_token: token) }
      assert_redirected_to list
      get list
      assert_select "a", text: "Review & Send Reimbursement", count: 0
      with_paypal_env(PAYPAL_PAYOUTS_ENABLED: "false") do
        get list
        assert_select "small", text: "Queued"
        assert_select ".confirmation-actions a", text: "View details"
        get edit_admin_reimbursement_request_path(request, filters)
        assert_select "button", text: "Reimbursement Details"
        assert_select "small, button", text: "Automated payouts are unavailable.", count: 0
        assert_select "a, button", text: "Review & Send Reimbursement", count: 0
      end
    end
  end

  test "finance reviews and queues the exact payout for a non-member registrant" do
    @recipient.update!(member: false)

    with_paypal_env do
      get admin_campsite_reimbursements_url
      assert_select "a", text: "Review & Send Reimbursement"
      refute_includes response.body, @destination.identifier
      assert_select "#campsite-reimbursement-#{@site.id} [role=tooltip]" do |tips|
        refute_includes tips.first.text, "pre-filled"
        assert_includes tips.first.text, "Enter the recipient and amount in PayPal. Verify both before paying."
      end
      get review_path
      assert_response :success
      assert_select "#payout-sandbox-warning", count: 0
      assert_includes response.body, @destination.identifier
      assert_includes response.body, "$84.25"
      token = css_select("input[name='payout_review_token']").first["value"]

      assert_enqueued_with(job: PaypalPayoutJob) { post send_path, params: { payout_review_token: token, amount_cents: 1 } }
      assert_response :see_other
      attempt = @site.reload.reimbursement_attempt
      assert_equal [ "queued", 8425, @recipient.id, @finance.id, @destination.identifier ],
        [ attempt.status, attempt.amount_cents, attempt.recipient_id, attempt.initiated_by_id, attempt.destination_identifier ]
      refute @site.registration_reimbursed?

      @destination.update!(identifier: "replacement@example.com")
      assert_equal "wallet-private@example.com", attempt.reload.destination_identifier
      get admin_trip_url(@trip)
      assert_response :success
      assert_select "#admin-campsite-#{@site.id} .campsite-fee-summary" do
        assert_select ".payout-destination-value", text: /Reimbursement account:\s*PayPal · replacement@example.com/
        assert_select ".campsite-reimbursement-details button.campsite-reimbursement-details-trigger", text: "Queued"
        assert_select ".campsite-reimbursement-details span.muted", text: "· PayPal · w•••@•••"
      end
      refute_includes response.body, attempt.destination_identifier
      assert_no_difference "CampsiteReimbursementAttempt.count" do
        post send_path, params: { payout_review_token: token }
        patch manual_path, params: manual_params
      end
      get_payout_details
      assert_response :success
      assert_select "dd.payout-destination-value", text: "wallet-private@example.com"
      refute_includes response.body, @destination.identifier
    end
  end

  test "completed site payouts show how the reimbursement was sent" do
    @site.create_campsite_reimbursement!.attempts.create!(
      source: "paypal", status: "succeeded", method: "paypal",
      trip_name: @trip.name, site_label: @site.site_number,
      amount_cents: @site.registration_fee_cents, completed_at: Time.utc(2026, 7, 5, 2),
      paypal_recipient_type: "PAYPAL_ID", destination_identifier: "ABCD2345EFGHJ",
      provider_transaction_id: "TEST-PAYOUT-TRANSACTION"
    )

    get admin_trip_url(@trip)
    assert_select "#admin-campsite-#{@site.id} .campsite-registration-reimbursement-modal turbo-frame[loading='lazy']"

    get admin_campsite_reimbursements_url, params: { filters: "1", reimbursement_status: [ "reimbursed" ] }
    assert_select "#campsite-reimbursement-#{@site.id} button", text: "Reimbursed - Via Site"

    assert_select "#campsite-reimbursement-#{@site.id} td[data-label=Status] time", text: "7/4/26"
    get registration_reimbursement_history_admin_trip_campsite_url(@trip, @site)
    assert_redirected_to admin_trip_url(@trip)

    get_payout_details
    assert_select "dd", text: "PayPal - Via Site"
    assert_select "dd", text: "TEST-PAYOUT-TRANSACTION"
    assert_select "dd.payout-destination-value", text: "ABCD2345EFGHJ"
  end

  test "a saved PayPal account ID must be replaced before queueing a new payout" do
    @destination.update_columns(paypal_recipient_type: "PAYPAL_ID", identifier: "ABCD2345EFGHJ")

    with_paypal_env do
      get admin_campsite_reimbursements_url
      assert_select "a", text: "Review & Send Reimbursement", count: 0
      assert_select "p", text: CampsiteReimbursementPayment::DESTINATION_UPDATE_MESSAGE

      get review_path
      assert_response :see_other
      assert_equal CampsiteReimbursementPayment::DESTINATION_UPDATE_MESSAGE, flash[:alert]
      assert_no_difference("CampsiteReimbursementAttempt.count") { post send_path, params: { payout_review_token: "unused" } }
      assert_equal CampsiteReimbursementPayment::DESTINATION_UPDATE_MESSAGE, flash[:alert]
    end
  end

  {
    "Venmo handle" => [ { wallet: "venmo", identifier: "cragmont-test" }, PaypalPayoutsClient::VENMO_SANDBOX_MESSAGE ],
    "Venmo email" => [ { wallet: "venmo", venmo_recipient_type: "EMAIL", identifier: "venmo@example.com" }, PaypalPayoutsClient::VENMO_SANDBOX_MESSAGE ],
    "Venmo phone" => [ { wallet: "venmo", venmo_recipient_type: "PHONE", identifier: "415-555-0123" }, PaypalPayoutsClient::VENMO_SANDBOX_MESSAGE ],
    "PayPal phone" => [ { paypal_recipient_type: "PHONE", identifier: "415-555-0123" }, PaypalPayoutsClient::PHONE_SANDBOX_MESSAGE ]
  }.each do |label, (attributes, warning)|
    test "sandbox warns during #{label} review and lets finance queue a test" do
      @destination.update!(attributes)

      with_paypal_env do
        get admin_campsite_reimbursements_url
        assert_select "a", text: "Review & Send Reimbursement"

        get review_path
        assert_response :success
        assert_select "#payout-sandbox-warning", text: warning
        token = css_select("input[name='payout_review_token']").first["value"]

        assert_enqueued_with(job: PaypalPayoutJob) { post send_path, params: { payout_review_token: token } }
        assert_response :see_other
        assert_equal "Sandbox test payout queued.", flash[:notice]
        assert_equal "sandbox", @site.reload.reimbursement_attempt.paypal_environment
      end
    end
  end

  test "changes after review require a new confirmation" do
    with_paypal_env do
      get review_path
      token = css_select("input[name='payout_review_token']").first["value"]
      @destination.update!(identifier: "replacement@example.com")
      assert_no_difference "CampsiteReimbursementAttempt.count" do
        post send_path, params: { payout_review_token: token }
      end
      assert_match "details changed", flash[:alert]
    end
  end

  test "coordinators cannot open the destination or submit either payment action" do
    coordinator = User.create!(first_name: "Assigned", last_name: "Coordinator", email: "coordinator@example.com", password: "password")
    @trip.update!(campsite_coordinator: coordinator)
    delete session_url
    log_in_as(coordinator)

    with_paypal_env do
      get admin_trip_url(@trip)
      assert_response :success
      assert_select "#admin-campsite-#{@site.id} .campsite-fee-summary .payout-destination-value", count: 0
      refute_includes response.body, @destination.identifier
      get review_path
      assert_response :redirect
      refute_includes response.body, @destination.identifier
      get_payout_details
      assert_response :redirect
      assert_no_difference "CampsiteReimbursementAttempt.count" do
        post send_path, params: { payout_review_token: "fabricated" }
        patch manual_path, params: manual_params
      end
    end
  end

  test "linked denial preserves the booking and closes both request and trip payment paths" do
    record = linked_request
    path = deny_admin_reimbursement_request_path(record)
    details = edit_admin_reimbursement_request_path(record)
    get details
    assert_select ".denial-modal form[action=?] textarea[required]", path
    version = css_select(".denial-modal input[name=version]").first["value"]
    manual_version = record.manual_reimbursement_version
    link_version = @site.reload.payment_link_version
    patch path, params: { version: version, denial_reason: "   " }
    assert_response :unprocessable_entity
    assert_select "dialog .form-errors", text: /Denial reason/
    assert record.reload.pending?
    with_paypal_env do
      get review_path
      token = css_select("input[name=payout_review_token]").first["value"]
      assert_no_difference [ "Trip.count", "Campsite.count", "CampsiteReimbursementAttempt.count" ] do
        patch path, params: { version: version, denial_reason: "Duplicate receipt" }
        assert_redirected_to admin_reimbursement_requests_path
        assert record.reload.denied?
        assert_equal @finance, record.denied_by
        assert_equal @site, record.campsite
        assert_equal @trip, @site.reload.trip
        assert_equal 8425, @site.registration_fee_cents
        assert_not @site.registration_reimbursed?
        assert_not @site.reimbursable_registration?
        patch path, params: { version: version, denial_reason: "Changed" }
        assert_equal "Duplicate receipt", record.reload.denial_reason
        assert_no_enqueued_jobs do
          post send_path, params: { payout_review_token: token }
          assert_match(/denied/, flash[:alert])
          get review_path
          assert_response :redirect
          patch manual_path, params: manual_params
          assert_match(/denied/, flash[:alert])
          patch record_manual_reimbursement_admin_reimbursement_request_path(record), params: {
            manual_version: manual_version, manual_reimbursement: manual_params[:campsite]
          }
          post send_payout_admin_reimbursement_request_path(record), params: { payout_review_token: token }
        end
      end
    end
    get details
    assert_select ".denial-reason", text: "Duplicate receipt"
    assert_select ".denial-modal, .request-manual-reimbursement, .reimbursement-shortcuts", count: 0
    get admin_campsite_reimbursements_path
    assert_select "#campsite-reimbursement-#{@site.id}", count: 0
    get admin_campsite_reimbursements_path(filters: "1", reimbursement_status: [ "all" ])
    assert_select "#campsite-reimbursement-#{@site.id}", text: /Reimbursement denied/
    assert_select "#campsite-reimbursement-#{@site.id} .finance-payment", count: 0
    get admin_campsite_payment_link_path(@site), headers: { "X-Reimbursement-Version" => link_version }, as: :json
    assert_response :conflict
    log_in_as(@recipient)
    get reimbursement_path(record)
    assert_select ".denial-reason", text: "Duplicate receipt"
  end

  test "linked denial requires finance access and fresh site and payment history" do
    record = linked_request
    path = deny_admin_reimbursement_request_path(record)
    fields = { version: record.review_version, denial_reason: "Duplicate" }
    log_in_as @recipient
    patch path, params: fields, as: :json
    assert_response :forbidden
    log_in_as @finance
    @site.update!(site_number: "New site")
    patch path, params: fields
    assert record.reload.pending?
    fields[:version] = record.review_version
    attempt = @site.create_campsite_reimbursement!.attempts.create!(source: "paypal", method: "venmo",
      status: "processing", amount_cents: 8425, trip_name: "Reservation", site_label: "New site")
    get edit_admin_reimbursement_request_path(record)
    assert_select ".denial-modal", count: 0
    patch path, params: fields.merge(version: record.reload.review_version)
    assert record.reload.pending?
    attempt.update!(status: "failed")
    patch path, params: fields
    assert record.reload.pending?
    assert record.deniable?
    patch manual_path, params: manual_params
    assert record.reload.paid?
    patch path, params: fields.merge(version: record.review_version)
    assert record.reload.paid?
    assert_nil record.denied_at
  end

  test "legacy paid sites cannot be denied and a deleted trip has no attribution link" do
    record = linked_request
    version = record.review_version
    @site.update!(registration_reimbursed_at: Time.current, registration_reimbursed_by: @finance,
      registration_reimbursement_method: "check", registration_reimbursement_recorded_by: @finance)
    assert_not record.reload.deniable?
    [ version, record.review_version ].each do |token|
      patch deny_admin_reimbursement_request_path(record), params: { version: token, denial_reason: "Duplicate" }
      assert_not record.reload.denied?
    end
    @trip.update_column(:deleted_at, Time.current)
    get edit_admin_reimbursement_request_path(record)
    assert_response :success
    assert_select ".finance-attribution dt", text: "Added to Trip by"
    assert_select ".finance-attribution a, .denial-modal", count: 0
  end

  test "manual payment moves a linked request to paid for finance and the member" do
    request = @recipient.reimbursement_requests.create!(campground: campgrounds(:hidden_valley), campsite: @site,
      arrival_date: @site.arrival_date, checkout_date: @site.checkout_date, fees_paid: "84.25",
      field_confirmations: ReimbursementRequest::REVIEW_FIELDS.index_with { @finance.id })
    patch manual_path, params: manual_params
    assert request.reload.paid?

    get admin_reimbursement_requests_path(status: "pending")
    assert_select "#reimbursement_request_#{request.id}", count: 0
    get admin_reimbursement_requests_path(status: "paid")
    assert_select "#reimbursement_request_#{request.id} td[data-label='Status'] .status", text: "Paid"
    assert_select "#reimbursement_request_#{request.id} .campsite-recorder", "Recorded by #{@finance.full_name}"

    log_in_as(@recipient)
    get reimbursements_path
    assert_select "table[aria-label='Paid reimbursement requests'] td", text: "$84.25"
  end

  test "manual recording is available with the API disabled and saves a confirmation number" do
    with_paypal_env(PAYPAL_PAYOUTS_ENABLED: "false") do
      get review_path
      assert_response :redirect
      assert_no_enqueued_jobs { patch manual_path, params: manual_params }
      assert @site.reload.registration_reimbursed?
      attempt = @site.reimbursement_attempt
      assert_equal [ "other", "CHECK-123", "Club account", @finance.id, @recipient.id ],
        [ attempt.method, attempt.manual_reference, attempt.manual_notes, attempt.manual_sender_id, attempt.recipient_id ]
      get_payout_details
      assert_select "dd", text: "Other - Manually Sent"
      assert_select "dd", text: "CHECK-123"
    end
  end

  test "finance can cancel an unsubmitted payout and then record an external payment" do
    with_paypal_env do
      get review_path
      token = css_select("input[name='payout_review_token']").first["value"]
      post send_path, params: { payout_review_token: token }
      attempt = @site.reload.reimbursement_attempt
      get admin_campsite_reimbursements_url
      assert_select "button", text: "Cancel queued payout"

      post cancel_registration_payout_admin_trip_campsite_url(@trip, @site)
      assert_equal "canceled", attempt.reload.status
      patch manual_path, params: manual_params
      assert @site.reload.registration_reimbursed?
    end
  end

  private

  def get_payout_details
    get registration_reimbursement_history_admin_trip_campsite_url(@trip, @site),
      headers: { "Turbo-Frame" => ActionView::RecordIdentifier.dom_id(@site, :reimbursement_attempts) }
  end

  def linked_request
    @recipient.reimbursement_requests.create!(campground: @site.campground, campsite: @site,
      campsite_number: @site.site_number, registration_number: "REG-11",
      receipts: [ { io: File.open(Rails.root.join("public/icon.png")), filename: "example.png" } ],
      arrival_date: @site.arrival_date, checkout_date: @site.checkout_date, fees_paid: "84.25",
      field_confirmations: ReimbursementRequest::REVIEW_FIELDS.index_with { @finance.id })
  end

  def review_path
    review_registration_payout_admin_trip_campsite_url(@trip, @site)
  end

  def send_path
    send_registration_payout_admin_trip_campsite_url(@trip, @site)
  end

  def manual_path
    record_registration_reimbursement_admin_trip_campsite_url(@trip, @site)
  end

  def manual_params
    { manual_version: @site.reload.manual_reimbursement_version, campsite: { registration_reimbursed_by_id: @finance.id, registration_reimbursed_at: Date.current.iso8601,
      registration_reimbursement_method: "other", registration_reimbursement_notes: "Club account", manual_reference: "CHECK-123" } }
  end
end

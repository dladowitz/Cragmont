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

  test "finance can review and pay a confirmed request without a trip exactly once" do
    submission = @recipient.reimbursement_requests.create!(campground: campgrounds(:hidden_valley),
      arrival_date: @site.arrival_date, checkout_date: @site.checkout_date, fees_paid: "60.25")
    filters = { status: "all", page: "1" }
    list = admin_reimbursement_requests_path(filters)
    review = review_payout_admin_reimbursement_request_path(submission, filters)
    send_request = send_payout_admin_reimbursement_request_path(submission, filters)
    with_paypal_env do
      get list
      assert_select "button[disabled]", text: "Review & Send Reimbursement"
      get review
      assert_redirected_to list
      submission.update!(field_confirmations: ReimbursementRequest::REVIEW_FIELDS.index_with { @finance.id })
      get list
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
      get list
      assert_select "button", text: "Reimbursement Details"
      get payout_history_admin_reimbursement_request_path(submission),
        headers: { "Turbo-Frame" => ActionView::RecordIdentifier.dom_id(submission, :reimbursement_attempts) }
      assert_select "dd", text: "$60.25"
      attempt.update!(status: "returned")
      assert submission.reload.pending?
    end
  end

  test "requests list opens the existing payout review and preserves list filters" do
    request = @recipient.reimbursement_requests.create!(campground: campgrounds(:hidden_valley), campsite: @site,
      arrival_date: @site.arrival_date, checkout_date: @site.checkout_date, fees_paid: "84.25")
    filters = { status: "all", page: "1" }
    list = admin_reimbursement_requests_path(filters)
    origin = filters.merge(return_to: "reimbursement_requests")
    with_paypal_env do
      get list
      assert_select "a", text: "Review & Send Reimbursement", count: 0
      assert_select "button[disabled]", text: "Review & Send Reimbursement"
      checks = ReimbursementRequest::REVIEW_FIELDS.index_with { @finance.id }
      request.update!(field_confirmations: checks.except("fees_paid"))
      get list
      assert_select "button[disabled]", text: "Review & Send Reimbursement"
      assert_select "a", text: "Review & Send Reimbursement", count: 0
      path = review_registration_payout_admin_trip_campsite_path(@trip, @site, origin)
      get path
      assert_redirected_to list
      request.update!(field_confirmations: checks)
      get list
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
    end
  end

  test "finance reviews and queues the exact payout for a non-member registrant" do
    @recipient.update!(member: false)

    with_paypal_env do
      get admin_campsite_reimbursements_url
      assert_select "a", text: "Review & Send Reimbursement"
      refute_includes response.body, @destination.identifier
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
      amount_cents: @site.registration_fee_cents, completed_at: Time.current,
      paypal_recipient_type: "PAYPAL_ID", destination_identifier: "ABCD2345EFGHJ",
      provider_transaction_id: "TEST-PAYOUT-TRANSACTION"
    )

    get admin_trip_url(@trip)
    assert_select "#admin-campsite-#{@site.id} .campsite-registration-reimbursement-modal turbo-frame[loading='lazy']"

    get admin_campsite_reimbursements_url, params: { filters: "1", reimbursement_status: [ "reimbursed" ] }
    assert_select "#campsite-reimbursement-#{@site.id} button", text: "Reimbursed - Via Site"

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

  test "manual payment moves a linked request to paid for finance and the member" do
    request = @recipient.reimbursement_requests.create!(campground: campgrounds(:hidden_valley), campsite: @site,
      arrival_date: @site.arrival_date, checkout_date: @site.checkout_date, fees_paid: "84.25",
      field_confirmations: ReimbursementRequest::REVIEW_FIELDS.index_with { @finance.id })
    patch manual_path, params: manual_params
    assert request.reload.paid?

    get admin_reimbursement_requests_path(status: "pending")
    assert_select "#reimbursement_request_#{request.id}", count: 0
    get admin_reimbursement_requests_path(status: "paid")
    assert_select "#reimbursement_request_#{request.id} td[data-label='Status']", text: "Paid"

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
      assert_equal [ "check", "CHECK-123", "Club account", @finance.id, @recipient.id ],
        [ attempt.method, attempt.manual_reference, attempt.manual_notes, attempt.manual_sender_id, attempt.recipient_id ]
      get_payout_details
      assert_select "dd", text: "Check - Manually Sent"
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
    { campsite: { registration_reimbursed_by_id: @finance.id, registration_reimbursed_at: Date.current.iso8601,
      registration_reimbursement_method: "check", registration_reimbursement_notes: "Club account", manual_reference: "CHECK-123" } }
  end
end

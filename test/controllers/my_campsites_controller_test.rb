require "test_helper"
require_relative "../support/paypal_payout_test_helper"

class MyCampsitesControllerTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper
  include PaypalPayoutTestHelper

  setup do
    @participant = users(:sam)
    @member = users(:alex)
    @payer = User.create!(first_name: "Pat", last_name: "Climber", email: "payer@example.test",
      password: "password", roles: [ roles(:finance_admin) ])
    @site = campsites(:jtree_a)
    @site.update!(registered_by: @participant, registration_fee_cents: 6543)
    @path = my_campsite_path(@site)
    log_in_as @participant
  end

  test "missing, blank and invalid filters show all reservations including paid sites" do
    put @path, params: receipt
    assert_redirected_to my_campsites_path(campsite_filter: "all", anchor: "payment_campsite_#{@site.id}")
    [ {}, { campsite_filter: "" }, { campsite_filter: "unknown" } ].each do |query|
      get my_campsites_path(**query)
      assert_select ".profile-campsite-filters a[aria-current]", /All\s*1/
      assert_select ".profile-campsite .campsite-paid", "Paid"
      assert_select ".campsite-awaiting", count: 0
    end
  end

  test "draft and deleted trips keep campground names but have no public or admin link" do
    trip = @site.trip
    assert trip.draft?
    [ nil, Time.current ].each do |deleted|
      trip.update_columns(deleted_at: deleted, status: "published") if deleted
      get my_campsites_path
      assert_select ".profile-campsite h2", /Hidden Valley/
      assert_select ".profile-campsite h2 a", count: 0
    end
  end

  test "only All flags reservations awaiting reimbursement and excludes cancellations" do
    %w[all not_reimbursed].each do |filter|
      get my_campsites_path(campsite_filter: filter)
      assert_select ".profile-campsite-club", text: /No payment recorded/, count: 0
      assert_select ".campsite-awaiting.warning-status", text: "Awaiting reimbursement", count: (filter == "all" ? 1 : 0)
      assert_select ".campsite-report-actions button", "Mark as reimbursed"
    end
    request = linked_request(@participant)
    request.update!(status: "denied", denial_reason: "Not covered")
    get my_campsites_path(campsite_filter: "not_reimbursed")
    assert_select ".campsite-request-denied", "Request denied"
    CampsiteCancellation.insert!({ campsite_id: @site.id, holder_id: @participant.id,
      requested_by_id: @payer.id, reimbursed_cents: 0, estimated_cents: 0 })
    get my_campsites_path
    assert_select ".campsite-awaiting", count: 0
    assert_select ".profile-campsite", /Cancellation requested/
  end

  test "only Recreation.gov reservation numbers link to My Reservations on every relevant card and dialog" do
    @site.update!(registration_number: "415-555-0123")
    get my_campsites_path
    assert_select ".campsite-number", text: /415-555-0123/, count: 2
    assert_select ".campsite-number a", count: 0

    linked_request(@participant)
    @site.campground.update!(recreation_gov: true)
    url = "https://www.recreation.gov/account/reservations"
    %w[all not_reimbursed].each do |filter|
      get my_campsites_path(campsite_filter: filter)
      assert_select ".campsite-number a[href=?][target=_blank][rel='noopener noreferrer']", url, text: "415-555-0123", count: 2
    end
    @site.update!(registration_number: nil)
    put @path, params: receipt
    get my_campsites_path(campsite_filter: "reimbursed")
    %w[.profile-campsite-reservation .campsite-details-dialog].each do |selector|
      assert_select "#{selector} .campsite-number a[href=?]", url, text: "LINKED-123"
    end
    CampsiteCancellation.insert!({ campsite_id: @site.id, holder_id: @participant.id,
      requested_by_id: @payer.id, reimbursed_cents: 6543, estimated_cents: 6543 })
    get my_campsites_path(campsite_filter: "cancellations")
    assert_select ".profile-campsite-reservation .campsite-number a[href=?]", url, text: "LINKED-123"
  end

  test "only active administrators are listed by name in Finance order" do
    other = User.create!(first_name: "Zoe", last_name: "B", password: "password", roles: [ roles(:platform_admin) ])
    first = User.create!(first_name: "Ada", last_name: "C", password: "password",
      roles: [ roles(:platform_admin), roles(:finance_admin) ])
    @site.update!(registration_number: "REG-001")
    get my_campsites_path
    assert_response :success
    assert_includes response.headers["Cache-Control"], "no-store"
    assert_select "#campsite-payments > .muted + .campsite-help", "Having trouble with a campsite or reimbursement? Contact Help."
    assert_select ".campsite-help a[href=?]", new_help_request_path, text: "Contact Help"
    assert_select ".profile-campsite-reservation .campsite-number", /Reservation #\s*Reservation number\s*REG-001/
    assert_select "dialog .campsite-number", /Reservation #\s*Reservation number\s*REG-001/
    assert_select "dialog h3", "Mark as reimbursed: $65.43"
    assert_select ".profile-campsite button", "Mark as reimbursed"
    assert_select ".profile-campsite-cost .muted", "Reservation fee"
    assert_select ".campsite-receipt-dialog" do
      assert_select "select[name='receipt[payer_id]'][required]" do
        assert_equal [ "Select an admin", first.full_name, @payer.full_name, other.full_name, @member.full_name ],
          css_select("select[name='receipt[payer_id]'] option").map(&:text)
      end
      assert_select "select[name='receipt[payment_method]'][required]" do
        assert_equal %w[other paypal venmo], css_select("select[name='receipt[payment_method]'] option").map { |o| o["value"] }.compact_blank.sort
      end
      assert_select "label", text: "Notes"
      assert_select "textarea[placeholder='optional, visible to admins']:not([required])[aria-describedby=notes_hint_campsite_#{@site.id}]"
      assert_select "#notes_hint_campsite_#{@site.id}[hidden]", "optional, visible to admins"
      assert_select "label .required-marker", count: 3
    end
    [ @payer.email, @member.email, "Finance Admin", "Super Admin", "Only you can see", "Club record" ].each do |text|
      refute_includes response.body, text
    end
    get admin_campsite_reimbursements_path, as: :json
    assert_response :forbidden
  end

  test "missing, malformed, inactive and stale choices fail without recording or sending" do
    former = User.create!(first_name: "Former", last_name: "Admin", password: "password", roles: [ roles(:trip_admin) ])
    former.update_column(:deleted_at, Time.current)
    assert_no_enqueued_jobs do
      assert_no_difference [ "CampsiteReimbursement.count", "CampsiteReimbursementAttempt.count" ] do
        [ { payer_id: "" }, { payer_id: "#{@payer.id}bad" }, { payer_id: @participant.id }, { payer_id: former.id },
          { payment_method: "" }, { payment_method: "check" }, { payment_method: "stripe" }, { paid_on: "" },
          { paid_on: "2026-02-30" }, { paid_on: "2099-01-01" } ].each do |invalid|
          put @path, params: receipt(**invalid), headers: stream
          assert_response :unprocessable_entity
          assert_select "turbo-stream[action=update][target=receipt_errors_campsite_#{@site.id}]"
        end
        @payer.roles.clear
        put @path, params: receipt
        assert_response :unprocessable_entity
        assert_select ".campsite-receipt-errors [role=alert]", /current admin/
        assert_select "input[name='receipt[paid_on]'][value='2026-01-02']"
        assert_select "textarea", "Repaid in person"
      end
    end
  end

  test "participant report pays the standalone reservation once, fixes amount and recorder, never sends" do
    travel_to Time.utc(2026, 8, 5, 2) do
      get my_campsites_path
      assert_select "input[type=date][required][max='2026-08-04'][value='2026-08-04']"
      assert_select ".campsite-number", count: 0
      put @path, params: receipt(paid_on: "2026-08-05")
      assert_response :unprocessable_entity
      fields = receipt(user_id: @member.id, amount_cents: 1, initiated_by_id: @payer.id, source: "paypal", payer_name: "Spoof")
      assert_no_enqueued_jobs do
        assert_no_difference [ "ReimbursementRequest.count", "CampsiteAcknowledgment.count" ] do
          assert_difference "CampsiteReimbursementAttempt.count", 1 do
            2.times { put @path, params: fields.merge(campsite_filter: "not_reimbursed") }
          end
        end
      end
      assert_redirected_to my_campsites_path(campsite_filter: "not_reimbursed", anchor: "campsite-payments")
      follow_redirect!
      assert_select ".profile-campsite-empty", /All your campsites/
      assert_select "a[aria-current]", /Not reimbursed\s*0/
      assert_select ".profile-campsite-filters a", /Reimbursed\s*1/
      attempt = @site.reload.reimbursement_attempt
      assert @site.registration_reimbursed?
      assert_equal [ "member_reported", "succeeded", @participant, @participant, @payer, @payer.full_name, 6543, "paypal" ],
        [ attempt.source, attempt.status, attempt.recipient, attempt.initiated_by, attempt.manual_sender,
          attempt.manual_sender_name, attempt.amount_cents, attempt.method ]
      assert_equal Date.new(2026, 1, 2), attempt.completed_on
      assert_equal Time.current, attempt.created_at
      assert_equal "Repaid in person", attempt.manual_notes
      assert_nil attempt.destination_identifier
      get my_campsites_path(campsite_filter: "reimbursed")
      assert_select ".profile-campsite", count: 1 do
        assert_select ".campsite-paid", "Paid"
        assert_select "time[datetime='2026-01-02'] .paid-date-full", "Jan 2, 2026"
        assert_select "time[datetime='2026-01-02'] .paid-date-short", "1/2/26"
        assert_select "button", text: "Edit reimbursement", count: 0
        assert_select ".campsite-report-actions > .campsite-receipt > button", "Mark as not reimbursed"
        assert_select ".campsite-personal-note", /Pat Climber · PayPal/
        assert_select ".campsite-personal-note", "Repaid in person"
      end
      assert_equal 1, css_select(".profile-campsite-cost").sole.text.scan("$65.43").size
      delete @path
      assert_response :not_found
      assert_equal attempt.attributes, attempt.reload.attributes
    end
  end

  test "linked member report reaches both Finance lists, CSV and history and invalidates stale payment actions" do
    @site.update!(registered_by: @member)
    request = linked_request(@member)
    @member.create_payout_destination!(wallet: "venmo", identifier: "example-user", confirmed_at: Time.current)
    site_version = @site.reload.manual_reimbursement_version
    request_version = request.reload.manual_reimbursement_version
    site_link = @site.payment_link_version
    request_link = request.payment_link_version
    assert site_link && site_version && request_version
    with_paypal_env do
      payment = CampsiteReimbursementPayment.new(@site, @payer)
      _, token = payment.review
      log_in_as @member
      get my_campsites_path
      assert_select ".campsite-number", text: /Reservation #\s*Reservation number\s*LINKED-123/, count: 2
      assert_select ".receipt-effect", "Confirm reimbursement. Use the Help link for corrections."
      put @path, params: receipt
      assert_response :see_other
      assert request.reload.paid?
      assert_not ReimbursementRequest.finance_pending.exists?(request.id)
      get reimbursements_path
      assert_select "table[aria-label='Paid reimbursement requests'] a[href=?]", reimbursement_path(request)
      assert_nil @site.reload.manual_reimbursement_version
      assert_nil @site.payment_link_version
      assert_nil request.reload.manual_reimbursement_version
      log_in_as @payer
      get admin_campsite_reimbursements_path
      assert_select "#campsite-reimbursement-#{@site.id}", count: 0
      filter = { filters: "1", reimbursement_status: [ "reimbursed" ] }
      get admin_campsite_reimbursements_path(**filter)
      assert_select "#campsite-reimbursement-#{@site.id}" do
        assert_select "button", "Reimbursed · Member-reported"
        assert_select "time[datetime='2026-01-02']"
        assert_select ".finance-payment", count: 0
      end
      get admin_campsite_reimbursements_path(**filter, format: :csv)
      assert_includes response.body, "65.43,Yes,2026-01-02,Reimbursed · Member-reported,PayPal"
      get admin_reimbursement_requests_path(status: "paid")
      assert_select "#reimbursement_request_#{request.id} small", "Member-reported"
      get edit_admin_reimbursement_request_path(request)
      assert_select ".request-manual-reimbursement, .reimbursement-shortcuts", count: 0
      get registration_reimbursement_history_admin_trip_campsite_path(@site.trip, @site), headers: { "Turbo-Frame" => "history" }
      assert_select "dt", "Reported payer"
      assert_select "dt", "Reported at"
      [ "Jan 2, 2026", @member.full_name, @payer.full_name, "Repaid in person", "PayPal - Member-reported" ].each do |value|
        assert_select "dd", text: value
      end
      fields = { registration_reimbursed_by_id: @payer.id, registration_reimbursement_method: "other",
        registration_reimbursed_at: "2026-01-02" }
      assert_no_enqueued_jobs do
        assert_no_difference "CampsiteReimbursementAttempt.count" do
          patch record_registration_reimbursement_admin_trip_campsite_path(@site.trip, @site),
            params: { manual_version: site_version, campsite: fields }
          patch record_manual_reimbursement_admin_reimbursement_request_path(request),
            params: { manual_version: request_version, manual_reimbursement: fields }
          post send_registration_payout_admin_trip_campsite_path(@site.trip, @site), params: { payout_review_token: token }
          post send_payout_admin_reimbursement_request_path(request), params: { payout_review_token: token }
          get admin_campsite_payment_link_path(@site), headers: { "X-Reimbursement-Version" => site_link }, as: :json
          assert_response :conflict
          get venmo_admin_reimbursement_request_path(request), headers: { "X-Reimbursement-Version" => request_link }, as: :json
          assert_response :forbidden
          fake_paypal(->(_) { flunk "No PayPal calls permitted" }) { PaypalPayoutJob.perform_now(@site.reimbursement_attempt.id) }
        end
      end
    end
  end

  test "denied, withdrawn, unconfirmed, mismatched and already paid requests cannot be reported" do
    request = linked_request(@participant)
    stale = receipt
    assert_no_difference "CampsiteReimbursementAttempt.count" do
      [ { status: "denied", denial_reason: "Private reason" }, { status: "withdrawn" }, { status: "paid" },
        { status: "pending", fees_paid: "52" }, { fees_paid: "65.43", user: @member },
        { user: @participant, field_confirmations: {} } ].each do |changes|
        request.update!(changes)
        get my_campsites_path
        assert_select ".profile-campsite button, .campsite-receipt-dialog", count: 0
        assert_select ".danger-status", "Request denied" if request.denied?
        refute_includes response.body, "Private reason"
        refute_includes response.body, "LINKED-123" if request.user_id == @member.id
        put @path, params: stale, headers: stream
        assert_response :conflict
        assert_equal request.status, request.reload.status
      end
    end
  end

  test "login and current reservation ownership are required, even for an attending admin" do
    stale = receipt
    @site.update!(registration_number: "OLD-NUMBER")
    linked_request(@participant)
    put @path, params: receipt
    @site.update!(registered_by: @member)
    put @path, params: stale
    assert_response :not_found
    get my_campsites_path
    assert_select ".profile-campsite", count: 0
    log_in_as @member
    get my_campsites_path(campsite_filter: "all")
    assert_select "#payment_campsite_#{@site.id} .profile-campsite-club", /Check with Finance/
    [ "LINKED-123", "OLD-NUMBER", "Repaid in person", "Pat Climber" ].each { |value| refute_includes response.body, value }
    @site.update!(registered_by: @participant)
    create_campsite_signup!(campsite: @site, user: @member)
    put @path, params: stale
    assert_response :not_found
    reset!
    get my_campsites_path
    assert_redirected_to new_session_path(return_to: my_campsites_path)
    put @path, params: stale
    assert_redirected_to new_session_path(return_to: my_campsites_path)
  end

  test "stale amounts, zero fees, active attempts and missing versions are blocked" do
    stale = receipt
    assert_no_difference "CampsiteReimbursementAttempt.count" do
      put @path, params: receipt(version: nil), headers: stream
      assert_response :conflict
      [ 7777, 0 ].each do |amount|
        @site.update!(registration_fee_cents: amount)
        put @path, params: stale, headers: stream
        assert_response :conflict
      end
    end
    get profile_path
    assert_select ".profile-finance-links a[href=?]", my_campsites_path, text: "Campsite reservations"
    assert_select ".my-finances-nav a[href=?]", my_campsites_path, text: "Campsite reservations"
    assert_select ".profile-finance-links a[href=?]", reimbursements_path, text: "Reimbursements"
    assert_select ".my-finances-nav a[href=?]", reimbursements_path, text: "Reimbursements"
    get my_campsites_path
    assert_select ".profile-campsite-cost strong", "$0.00"
    assert_select ".profile-campsite button", count: 0
    @site.update!(registration_fee_cents: 6543)
    attempt = @site.create_campsite_reimbursement!.attempts.create!(recipient: @participant, source: "paypal",
      method: "paypal", status: "queued", amount_cents: 6543, trip_name: "Trip", site_label: "Site")
    CampsiteReimbursementAttempt::ACTIVE_STATUSES.each do |status|
      attempt.update!(status: status)
      assert_nil @site.reload.member_reimbursement_version
      put @path, params: stale, headers: stream
      assert_response :conflict
      assert_equal status, attempt.reload.status
    end
    attempt.update!(status: "succeeded", completed_at: Time.utc(2026, 6, 2, 1))
    put @path, params: stale, headers: stream
    assert_response :success
    get my_campsites_path(campsite_filter: "all")
    assert_select ".campsite-paid", count: 1
    assert_select "time .paid-date-full", "Jun 1, 2026"
    assert_select "time .paid-date-short", "6/1/26"
    assert_select ".campsite-details-trigger", "Show details"
    assert_select ".profile-campsite form, .campsite-report-actions", count: 0
    attempt.update_column(:completed_at, nil)
    get my_campsites_path
    assert_select ".profile-campsite-club", /Check with Finance/
    assert_select ".profile-campsite button, .profile-campsite time", count: 0
    attempt.update!(status: "returned")
    get my_campsites_path
    assert_select ".profile-campsite button", "Mark as reimbursed"
    assert_select ".profile-campsite-cost .muted", "Reservation fee"
    assert_select ".profile-campsite-club", /Payment returned/
  end

  test "a cancellation closes the form and invalidates a previously opened confirmation" do
    linked_request(@participant)
    stale = receipt
    CampsiteCancellation.insert!({ campsite_id: @site.id, holder_id: @participant.id,
      requested_by_id: @payer.id, reimbursed_cents: 0, estimated_cents: 0 })
    get my_campsites_path(campsite_filter: "not_reimbursed")
    assert_select ".profile-campsite", count: 0
    assert_select ".profile-campsite-empty", /See Cancellations/
    assert_select ".campsite-task a[href=?]", my_campsite_cancellation_path(@site)
    get my_campsites_path(campsite_filter: "cancellations")
    assert_select ".profile-campsite", /Cancellation requested/
    assert_select ".profile-campsite-club a[href=?]", my_campsite_cancellation_path(@site), text: "Please cancel this campsite"
    refute_includes response.body, "Check with Finance"
    refute_includes response.body, "Confirm cancellation"
    assert_select ".campsite-details-trigger", "Show details"
    assert_select ".profile-campsite form, .campsite-report-actions", count: 0
    assert_select ".campsite-details-dialog dt", text: /Paid|Recorded by|Repaid/, count: 0
    assert_no_difference "CampsiteReimbursementAttempt.count" do
      put @path, params: stale, headers: stream
      assert_response :conflict
    end
  end

  test "member confirmation cannot grant manual payment permissions or replace a payment that won the race" do
    version = @site.member_reimbursement_version
    stale = receipt
    fields = { sender_id: @payer.id, method: "venmo", date: "2026-01-02", notes: nil, reference: nil, version: version }
    assert_raises(CampsiteReimbursementPayment::Unavailable) do
      CampsiteReimbursementPayment.new(@site, @participant).record_manual!(**fields)
    end
    assert_raises(ActiveRecord::RecordNotFound) do
      CampsiteReimbursementPayment.new(@site, @member).report_received!(**fields.except(:reference))
    end
    attempt = CampsiteReimbursementPayment.new(@site, @payer).record_manual!(**fields)
    assert_no_difference "CampsiteReimbursementAttempt.count" do
      put @path, params: stale, headers: stream
      assert_response :success
      assert_equal attempt.attributes, @site.reload.reimbursement_attempt.attributes
    end
  end

  test "old marks are preserved without inventing a payment or payer and can be confirmed" do
    CampsiteAcknowledgment.insert!({ user_id: @participant.id, campsite_id: @site.id })
    get my_campsites_path
    assert_select ".campsite-personal-note", /Earlier checkmark/
    assert_select ".profile-campsite button", "Mark as reimbursed"
    assert_select ".profile-campsite-cost .muted", "Reservation fee"
    assert_nil @site.reload.reimbursement_attempt
    put @path, params: receipt(notes: "")
    assert @site.reload.registration_reimbursed?
    assert_nil @site.reimbursement_attempt.manual_notes
    assert_nil @participant.campsite_acknowledgments.sole.payer_name
  end

  test "a fresh member report requires reversal and preserves the withdrawn report" do
    put @path, params: receipt
    first = @site.reload.reimbursement_attempt
    initial = @site.member_correction_version
    assert initial.present?
    get my_campsites_path(campsite_filter: "reimbursed")
    assert_select ".campsite-recorder", "Recorded by #{@participant.full_name}"
    assert_select ".campsite-details-dialog dt", "Paid by"
    assert_select ".campsite-details-dialog dd", "Pat Climber"
    assert_select ".campsite-details-dialog dt", text: "Reported payer", count: 0
    assert_select ".campsite-retract-dialog input[name=version][value=?]", initial
    assert_select "form input[name='receipt[version]']", count: 0
    assert_raises(ActionController::RoutingError) do
      Rails.application.routes.recognize_path("#{@path}/correct_report", method: :patch)
    end
    assert_no_enqueued_jobs do
      assert_no_difference "CampsiteReimbursementAttempt.count" do
        put @path, params: receipt(version: initial, notes: "Overwrite"), headers: stream
        assert_response :success
        assert first.reload.succeeded?
        assert_equal "Repaid in person", first.manual_notes
      end
      retract(initial)
      assert_response :success
      assert first.reload.retracted?
      put @path, params: receipt(payer_id: @member.id, payment_method: "venmo", paid_on: "2026-01-03",
        notes: "Updated", amount_cents: 1, initiated_by_id: @member.id, source: "manual"), headers: stream
      assert_response :success
      current = @site.reload.reimbursement_attempt
      assert_equal [ "retracted", @participant, @payer, "paypal", "Repaid in person", Date.new(2026, 1, 2) ],
        [ first.reload.status, first.initiated_by, first.manual_sender, first.method, first.manual_notes, first.completed_on ]
      assert_equal [ "member_reported", @participant, @member, "venmo", "Updated", Date.new(2026, 1, 3), 6543 ],
        [ current.source, current.initiated_by, current.manual_sender, current.method, current.manual_notes, current.completed_on, current.amount_cents ]
      assert @site.registration_reimbursed?
      assert_nil @site.manual_reimbursement_version
      assert_stale_retraction(initial)
      assert_equal current, @site.reload.reimbursement_attempt
      patch retract_report_my_campsite_path(@site), params: { version: @site.member_correction_version }
      assert_response :unprocessable_entity
      assert current.reload.succeeded?
      retract(@site.member_correction_version)
      assert_response :success
      assert current.reload.retracted?
      assert_not @site.reload.registration_reimbursed?
      assert_nil @site.reimbursement_date
      assert @site.manual_reimbursement_version
      assert_equal 2, @site.campsite_reimbursement.attempts.count
      get my_campsites_path
      assert_select ".campsite-recorder, .campsite-personal-note, .campsite-paid, time", count: 0
      assert_select "a[aria-current]", /All\s*1/
      assert_select ".campsite-awaiting", "Awaiting reimbursement"
      assert_select ".profile-campsite button", "Mark as reimbursed"
    end
    log_in_as @payer
    get registration_reimbursement_history_admin_trip_campsite_path(@site.trip, @site), headers: { "Turbo-Frame" => "history" }
    assert_select "dt", text: "Withdrawn by", count: 2
    assert_select "dd", @participant.full_name
    assert_select "dd", "Updated"
    assert_select "dd", "Repaid in person"
    get admin_campsite_reimbursements_path
    assert_select "#campsite-reimbursement-#{@site.id} .finance-payment"
    assert_select "#campsite-reimbursement-#{@site.id} button", "Member report withdrawn"
    get admin_campsite_reimbursements_path(format: :csv)
    assert_includes response.body, "65.43,No,,Member report withdrawn,,"
  end

  test "reversal reopens only the linked request and pre-report Finance forms stay invalid" do
    request = linked_request(@participant)
    @participant.create_payout_destination!(wallet: "venmo", identifier: "example-user", confirmed_at: Time.current)
    before_site = @site.reload.manual_reimbursement_version
    before_link = @site.payment_link_version
    before_request = request.reload.manual_reimbursement_version
    with_paypal_env do
      payment = CampsiteReimbursementPayment.new(@site, @payer)
      _, before_review = payment.review
      assert_no_enqueued_jobs do
        put @path, params: receipt
        assert_response :see_other
        assert request.reload.paid?
        assert_not ReimbursementRequest.finance_pending.exists?(request.id)
        assert_nil request.manual_reimbursement_version
        log_in_as @payer
        get admin_campsite_reimbursements_path(filters: "1", reimbursement_status: [ "reimbursed" ])
        assert_select "#campsite-reimbursement-#{@site.id} .campsite-recorder", "Recorded by #{@participant.full_name}"
        get admin_reimbursement_requests_path(status: "paid")
        assert_select "#reimbursement_request_#{request.id} .campsite-recorder", "Recorded by #{@participant.full_name}"
        get edit_admin_reimbursement_request_path(request)
        assert_select ".campsite-recorder dt", "Recorded by"
        assert_select ".campsite-recorder dd", @participant.full_name
        log_in_as @participant
        latest = @site.reload.member_correction_version
        retract(latest)
        assert_response :success
        assert request.reload.pending?
        assert ReimbursementRequest.finance_pending.exists?(request.id)
        assert request.manual_reimbursement_version
        assert_not_equal before_request, request.manual_reimbursement_version
        assert_not_equal before_site, @site.reload.manual_reimbursement_version
        assert @site.payment_link_version
        assert_not_equal before_link, @site.payment_link_version
        assert_stale_retraction(latest)
        log_in_as @payer
        get edit_admin_reimbursement_request_path(request)
        assert_select ".finance-request-status dd", "Pending"
        assert_select ".request-manual-reimbursement"
        get admin_campsite_payment_link_path(@site), headers: { "X-Reimbursement-Version" => before_link }, as: :json
        assert_response :conflict
        fields = { sender_id: @member.id, method: "venmo", date: "2026-01-02", notes: nil, reference: nil }
        assert_raises(CampsiteReimbursementPayment::Unavailable) { payment.queue!(before_review) }
        assert_raises(CampsiteReimbursementPayment::Unavailable) { payment.record_manual!(**fields, version: before_site) }
        assert_raises(CampsiteReimbursementPayment::Unavailable) do
          payment.record_manual!(**fields, version: before_request, from_request: request)
        end
        admin_payment = payment.record_manual!(**fields, version: @site.reload.manual_reimbursement_version)
        assert request.reload.paid?
        get admin_campsite_reimbursements_path(filters: "1", reimbursement_status: [ "reimbursed" ])
        assert_select "#campsite-reimbursement-#{@site.id} .campsite-recorder", "Recorded by #{@payer.full_name}"
        get admin_reimbursement_requests_path(status: "paid")
        assert_select "#reimbursement_request_#{request.id} .campsite-recorder", "Recorded by #{@payer.full_name}"
        log_in_as @participant
        get my_campsites_path(campsite_filter: "reimbursed")
        assert_select ".campsite-recorder", "Recorded by #{@payer.full_name}"
        assert_select ".campsite-details-dialog dt", "Paid by"
        assert_select ".campsite-details-dialog dd", @member.full_name
        assert_select ".campsite-details-trigger", "Show details"
        assert_select ".profile-campsite form, .campsite-report-actions", count: 0
        assert_select ".campsite-details-dialog dt", text: /Notes|Reported payer/, count: 0
        assert_stale_retraction(latest)
        assert_equal admin_payment.attributes, admin_payment.reload.attributes
        assert request.reload.paid?
      end
    end
  end

  test "only a current holder who originated the report can reverse it and stale changes are blocked" do
    put @path, params: receipt
    version = @site.reload.member_correction_version
    log_in_as @member
    retract(version)
    assert_response :not_found
    @site.update!(registered_by: @member)
    assert_stale_retraction(version)
    assert_nil @site.reload.member_correction_version
    get my_campsites_path(campsite_filter: "reimbursed")
    assert_select ".campsite-recorder, .campsite-report-actions, .campsite-details", count: 0
    @site.update!(registered_by: @participant, registration_fee_cents: 7777)
    log_in_as @participant
    assert_stale_retraction(version)
    assert_nil @site.reload.member_correction_version
    assert @site.reimbursement_attempt.succeeded?
  end

  test "automated payments and unrecorded historical recorders cannot be claimed as member reports" do
    attempt = @site.create_campsite_reimbursement!.attempts.create!(source: "paypal", recipient: @participant,
      initiated_by: @participant, initiator_name: @participant.full_name, status: "succeeded", method: "paypal",
      amount_cents: 6543, completed_at: 1.day.ago, trip_name: "Trip", site_label: "Site")
    get my_campsites_path(campsite_filter: "reimbursed")
    assert_select ".campsite-recorder", "Recorded by PayPal (automatic) · initiated by #{@participant.full_name}"
    assert_select ".campsite-details-dialog dd", "PayPal (automatic) · initiated by #{@participant.full_name}"
    assert_select ".campsite-details-dialog dd", "Cragmont via PayPal"
    assert_select ".profile-campsite form, .campsite-report-actions", count: 0
    assert_stale_retraction("forged")
    assert_equal attempt.attributes, attempt.reload.attributes
    attempt.update_columns(source: "manual", initiated_by_id: nil, initiator_name: nil, manual_sender_id: @payer.id)
    get my_campsites_path(campsite_filter: "reimbursed")
    assert_select ".campsite-recorder", "Recorded by Unknown"
    assert_select ".campsite-details-dialog dd", @payer.full_name
    assert_stale_retraction("forged")
  end

  test "only current actionable wallet notices for this holder appear across filters" do
    ledger = @site.create_campsite_reimbursement!
    attempt = ledger.attempts.create!(source: "paypal", recipient: @participant, method: "venmo", status: "unclaimed",
      amount_cents: 6543, trip_name: "Trip", site_label: "Site", destination_identifier: "private@example.test")
    get my_campsites_path(campsite_filter: "reimbursed")
    assert_select ".campsite-task", /Check your Venmo account/
    assert_select ".campsite-task > .status:first-child", "Payment unclaimed"
    refute_includes response.body, "private@example.test"
    attempt.update!(status: "failed")
    get my_campsites_path
    assert_select ".campsite-task", count: 0
    attempt.update!(provider_item_id: "TEST123")
    get my_campsites_path
    assert_select ".campsite-task a[href=?]", reimbursements_path(anchor: "reimbursement-account-heading")
    assert_select ".campsite-task a[href=?]", new_help_request_path
    ledger.attempts.create!(source: "paypal", recipient: @participant, method: "venmo", status: "succeeded",
      completed_at: Time.current, amount_cents: 6543, trip_name: "Trip", site_label: "Site")
    get my_campsites_path
    assert_select ".campsite-task", count: 0
  end

  private

  def retract(version)
    patch retract_report_my_campsite_path(@site), params: { version: version, confirm_retraction: "1" }, headers: stream
  end

  def assert_stale_retraction(version)
    assert_no_difference "CampsiteReimbursementAttempt.count" do
      retract(version)
      assert_response :conflict
    end
  end

  def receipt(**extra)
    { receipt: { payer_id: @payer.id, payment_method: "paypal", paid_on: "2026-01-02",
      notes: "Repaid in person", version: @site.reload.member_reimbursement_version }.merge(extra) }
  end

  def stream
    { "Accept" => "text/vnd.turbo-stream.html" }
  end

  def linked_request(user)
    user.reimbursement_requests.create!(campsite: @site, campground: @site.campground, campsite_number: @site.site_number,
      arrival_date: @site.arrival_date, checkout_date: @site.checkout_date, fees_paid: "65.43", registration_number: "LINKED-123",
      field_confirmations: ReimbursementRequest::REVIEW_FIELDS.index_with { @payer.id })
  end
end

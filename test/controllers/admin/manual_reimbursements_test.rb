require "test_helper"
require_relative "../../support/paypal_payout_test_helper"

class Admin::ManualReimbursementsTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper
  include PaypalPayoutTestHelper

  setup do
    @admin = assign_role(users(:alex), :finance_admin)
    @payer = create_admin("Zoe", :trip_admin)
    @member = users(:sam)
    @expense = @member.reimbursement_requests.create!(request_type: "club_expense", expense_date: "2026-06-30",
      description: "Food for the club dinner", paid_to: "Summit Market", fees_paid: "35.40")
    log_in_as(@admin)
  end

  test "both recording routes reject new checks while historical checks retain their label" do
    site = campsites(:yosemite_a)
    site.update!(registered_by: @member, registration_fee_cents: 5000)
    assert_no_difference "CampsiteReimbursementAttempt.count" do
      version = open_form(@expense)
      assert_select "select option[value=check]", count: 0
      assert_select "select option[value=other]", "Other"
      record(@expense, version, registration_reimbursement_method: "check")
      assert_response :unprocessable_entity
      get admin_campsite_reimbursements_path
      assert_select "#campsite-reimbursement-#{site.id} option[value=check]", count: 0
      assert_select "#campsite-reimbursement-#{site.id} option[value=other]", "Other"
      patch record_registration_reimbursement_admin_trip_campsite_path(site.trip, site), params: {
        manual_version: site.manual_reimbursement_version, campsite: { registration_reimbursed_by_id: @payer.id,
          registration_reimbursement_method: "check", registration_reimbursed_at: "2026-01-02" }
      }
      assert_match(/how it was paid/, flash[:alert])
    end
    attempt = site.create_campsite_reimbursement!.attempts.create!(source: "manual", method: "check", status: "succeeded",
      completed_at: 1.day.ago, manual_sender: @payer, recipient: @member, amount_cents: 5000, trip_name: "Trip", site_label: "A")
    assert_equal "Check", attempt.method_label
    get registration_reimbursement_history_admin_trip_campsite_path(site.trip, site), headers: { "Turbo-Frame" => "history" }
    assert_select "dd", "Check - Manually Sent"
  end

  test "finance records a payment already made without a receipt, payout account, confirmations or payout jobs" do
    assert_nil @member.payout_destination
    assert_empty @expense.field_confirmations
    with_paypal_env(PAYPAL_PAYOUTS_ENABLED: "false") do
      version = open_form(@expense)
      assert_select ".request-manual-reimbursement dialog" do
        assert_select "strong", text: "No money will be sent."
        assert_select "dd", text: @member.full_name
        assert_select ".manual-reimbursement-summary > div:last-child" do
          assert_select "dt", text: "Recorded by"
          assert_select "dd", text: "#{@admin.full_name} (you)"
        end
        assert_select "dd", text: "$35.40"
        assert_select "dd", text: /Summit Market.*Food for the club dinner/
        assert_select "label .required-marker", count: 3
        assert_select "input[required], select[required]", count: 3
        assert_select "input[type=submit][data-turbo-submits-with]", count: 1
      end
      assert_no_enqueued_jobs do
        assert_difference "CampsiteReimbursementAttempt.count", 1 do
          record(@expense, version, amount_cents: 1, recipient_id: @admin.id, initiated_by_id: @member.id,
            source: "paypal", description: "Changed")
        end
      end
      assert_redirected_to admin_reimbursement_requests_path(status: "paid")
      assert @expense.reload.paid?
      attempt = @expense.reimbursement_attempt
      assert_equal [ "manual", "succeeded", 3540, @member, @admin, @payer, "other" ],
        [ attempt.source, attempt.status, attempt.amount_cents, attempt.recipient, attempt.initiated_by, attempt.manual_sender, attempt.method ]
      assert_equal [ @payer.full_name, @admin.full_name, "Club funds", "REF-35", Date.new(2026, 7, 4) ],
        [ attempt.manual_sender_name, attempt.initiator_name, attempt.manual_notes, attempt.manual_reference, attempt.completed_on ]
      assert_equal [ "Food for the club dinner", "Summit Market", @expense.expense_date ],
        [ attempt.expense_description, attempt.expense_paid_to, attempt.expense_date ]
      assert_nil attempt.destination_identifier
      assert_no_difference "CampsiteReimbursementAttempt.count" do
        record(@expense, version)
        assert_redirected_to edit_admin_reimbursement_request_path(@expense)
      end
      get admin_reimbursement_requests_path(status: "paid")
      assert_select "#reimbursement_request_#{@expense.id} a", text: "View details"
      get edit_admin_reimbursement_request_path(@expense)
      assert_select "button", text: "Reimbursement Details"
      get payout_history_admin_reimbursement_request_path(@expense), headers: { "Turbo-Frame" => "history" }
      assert_response :success
      [ "Other - Manually Sent", "REF-35", "Club funds", "Jul 4, 2026", @payer.full_name, @admin.full_name ].each do |value|
        assert_select "dd", text: value
      end
      log_in_as(@member)
      get reimbursements_path(status: "paid")
      assert_select "td", text: "$35.40"
      assert_no_match(/REF-35|Club funds/, response.body)
    end
  end

  test "full length club descriptions survive review and the payment history snapshot" do
    description = "Club supplies " * 71 + "snacks"
    assert_equal 1000, description.size
    @expense.update!(description: description)
    version = open_form(@expense)
    assert_select ".requester-description dd", text: "Cragmont Climbing: #{description}"
    assert_no_enqueued_jobs { record(@expense, version) }
    assert @expense.reload.paid?
    assert_equal description, @expense.reimbursement_attempt.reload.expense_description
    get edit_admin_reimbursement_request_path(@expense)
    assert_select "dialog p.expense-description", text: description
  end

  test "an editable method defaults to the requester's wallet only on initial display" do
    @admin.create_payout_destination!(wallet: "venmo", identifier: "admin-test", confirmed_at: Time.current)
    campsite = reservation
    confirm(campsite)
    field = "select[name='manual_reimbursement[registration_reimbursement_method]']"
    assert_no_difference "CampsiteReimbursementAttempt.count" do
      [ @expense, campsite ].each do |request|
        open_form(request)
        assert_select "#{field} option:first-child[value='']", text: "Select a method"
        assert_select "#{field} option[selected]", count: 0
      end
      destination = @member.create_payout_destination!(wallet: "paypal", identifier: "requester@example.test", confirmed_at: Time.current)
      { "paypal" => "requester@example.test", "venmo" => "test-camper" }.each do |wallet, identifier|
        destination.update!(wallet: wallet, identifier: identifier)
        [ @expense, campsite ].each do |request|
          version = open_form(request)
          assert_select "#{field}[required]:not([disabled]) option[selected][value=?]", wallet
          record(request, version, registration_reimbursement_method: "other", registration_reimbursed_at: "")
          assert_response :unprocessable_entity
          assert_select "#{field} option[selected][value=other]"
          assert_equal wallet, destination.reload.wallet
          assert request.reload.pending?
        end
      end
    end
  end

  test "only current admins appear once, ordered by highest priority then name for both request types" do
    combined = create_admin("Bryn", :platform_admin, :finance_admin, :trip_admin)
    platform = create_admin("Drew", :platform_admin)
    multi = create_admin("Cora", :technical_admin, :platform_admin)
    site = create_admin("Ada", :super_admin)
    tech = create_admin("Bianca", :technical_admin)
    deleted = create_admin("Eli", :finance_admin)
    deleted.update_column(:deleted_at, Time.current)
    campsite = reservation
    confirm(campsite)
    link_to_trip(campsite)
    [ @expense, campsite ].each do |request|
      version = open_form(request)
      options = css_select("select[name='manual_reimbursement[registration_reimbursed_by_id]'] option")
      assert_select ".manual-reimbursement-summary > div:last-child dd", text: "#{@admin.full_name} (you)"
      assert_equal "Select an admin", options.first.text
      assert_equal "#{@admin.full_name} (Finance Admin, Site Admin)", options[1].text
      assert_equal "#{combined.full_name} (Finance Admin, Super Admin, Trip Admin)", options[2].text
      assert_equal "#{multi.full_name} (Super Admin, Technical Admin)", options[3].text
      assert_equal "#{site.full_name} (Site Admin)", options[5].text
      assert_equal [ @admin, combined, multi, platform, site, tech, @payer ].map(&:id), options.drop(1).map { |option| option["value"].to_i }
      assert_no_difference [ "CampsiteReimbursementAttempt.count", "CampsiteReimbursement.count" ] do
        [ @member, deleted ].each do |ineligible|
          record(request, version, registration_reimbursed_by_id: ineligible.id)
          assert_response :unprocessable_entity
          assert_select "dialog [role=alert]", text: /Select a current admin/
          assert request.reload.pending?
        end
      end
      record(request, version, registration_reimbursed_by_id: site.id)
      assert request.reload.paid?
      attempt = (request.campsite || request).reimbursement_attempt
      assert_equal @admin.full_name, attempt.initiator_name
      assert_equal [ site, @admin, @member ], [ attempt.manual_sender, attempt.initiated_by, attempt.recipient ]
    end
  end

  test "losing the last admin role prevents recording from a stale form and preserves past payments" do
    assign_role(@payer, :technical_admin)
    version = open_form(@expense)
    campsite = reservation
    confirm(campsite)
    old = open_form(campsite)
    @payer.roles.delete(roles(:technical_admin))
    record(@expense, version)
    assert @expense.reload.paid?
    @payer.roles.clear
    assert_no_difference "CampsiteReimbursementAttempt.count" do
      record(campsite, old)
      assert_response :unprocessable_entity
      assert_select "dialog [role=alert]", text: /Select a current admin/
      assert_select "dialog select option[value=?]", @payer.id.to_s, count: 0
      assert campsite.reload.pending?
    end
    assert_equal @payer, @expense.reload.reimbursement_attempt.manual_sender
    get payout_history_admin_reimbursement_request_path(@expense), headers: { "Turbo-Frame" => "history" }
    assert_select "dd", text: @payer.full_name
  end

  test "only authorized finance reviewers can record a payment" do
    version = open_form(@expense)
    assert_no_difference "CampsiteReimbursementAttempt.count" do
      log_in_as(@member)
      record(@expense, version)
      assert_redirected_to root_path
      assign_role(@member, :trip_admin)
      record(@expense, version)
      assert_redirected_to root_path
      delete session_path
      record(@expense, version)
      assert_redirected_to new_session_path
    end
  end

  test "list buttons use the same eligibility as details even with automated payments unavailable" do
    campsite = reservation
    with_paypal_env(PAYPAL_PAYOUTS_ENABLED: "false") do
      get admin_reimbursement_requests_path(status: "all")
      assert_select ".finance-payable-action", text: "View details to pay or record reimbursement", count: 1
      assert_select "#reimbursement_request_#{campsite.id} a", text: "View details"
      confirm(campsite)
      link_to_trip(campsite)
      get admin_reimbursement_requests_path
      [ @expense, campsite ].each do |request|
        assert_select "#reimbursement_request_#{request.id} .confirmation-actions" do
          assert_select "a, button", count: 1
          assert_select "a.button.finance-payable-action[href=?]", edit_admin_reimbursement_request_path(request, status: "pending", page: 1),
            text: "View details to pay or record reimbursement"
        end
      end
      assert_select ".confirmation-actions form, turbo-frame#manual_reimbursement, [name=manual_version]", count: 0
      @expense.update!(status: "withdrawn")
      record(campsite, open_form(campsite))
      get admin_reimbursement_requests_path(status: "all")
      assert_select ".confirmation-actions a", text: "View details", count: 2
      assert_select ".confirmation-actions button, .finance-payable-action", count: 0
    end
  end

  test "linked campsites show history only for a recorded legacy reimbursement or an actual payout attempt" do
    request = reservation
    confirm(request)
    site = link_to_trip(request)
    site.create_campsite_reimbursement!
    get edit_admin_reimbursement_request_path(request)
    assert_select "button", text: "Reimbursement Details", count: 0
    assert_select "h2", text: "View Campsite Details"
    assert_select "button.secondary", text: "Record manual reimbursement"

    site.update!(registration_reimbursed_at: Date.new(2026, 7, 4), registration_reimbursed_by: @admin,
      registration_reimbursement_recorded_by: @admin, registration_reimbursement_method: "check",
      registration_reimbursement_notes: "Paid at the picnic")
    get edit_admin_reimbursement_request_path(request)
    assert_select "button", text: "Reimbursement Details", count: 1
    assert_select "button", text: "Record manual reimbursement", count: 0
    assert_select "dd", text: "Paid at the picnic"
    assert_select "dd", text: "Check - Manually Sent"

    site.update!(registration_reimbursed_at: nil, registration_reimbursed_by: nil, registration_reimbursement_recorded_by: nil,
      registration_reimbursement_method: nil, registration_reimbursement_notes: nil)
    attempt = site.campsite_reimbursement.attempts.create!(source: "paypal", method: "paypal", status: "processing",
      amount_cents: 7325, trip_name: site.trip.name, site_label: site.site_number)
    %w[processing failed returned].each do |status|
      attempt.update!(status: status)
      get edit_admin_reimbursement_request_path(request)
      assert_select "button", text: "Reimbursement Details", count: 1
      assert_select "button", text: "Record manual reimbursement", count: attempt.active? ? 0 : 1
      assert_select "turbo-frame[src=?]", registration_reimbursement_history_admin_trip_campsite_path(site.trip, site)
    end
  end

  test "invalid manual payments keep the form and do not change the request or create a ledger" do
    version = open_form(@expense)
    assert_no_difference [ "CampsiteReimbursement.count", "CampsiteReimbursementAttempt.count" ] do
      [ { registration_reimbursed_by_id: -1 }, { registration_reimbursement_method: "stripe" },
        { registration_reimbursed_at: "" }, { registration_reimbursed_at: 2.days.from_now.to_date.iso8601 },
        { manual_reference: "x" * 256 } ].each do |values|
        record(@expense, version, **values)
        assert_response :unprocessable_entity
        assert_select ".request-manual-reimbursement[data-modal-open-value=true] [role=alert]"
        assert_select "textarea[name='manual_reimbursement[registration_reimbursement_notes]']", text: "Club funds"
        assert @expense.reload.pending?
      end
    end
  end

  test "changed request data, receipts, old payment history and closed states block stale forms" do
    version = open_form(@expense)
    assert_no_difference "CampsiteReimbursementAttempt.count" do
      [ nil, "forged" ].each { |invalid| record(@expense, invalid) }
      @expense.update!(fees_paid: "56.70")
      record(@expense, version)
      assert_match(/changed/, flash[:alert])
      version = open_form(@expense)
      @expense.receipts.attach(io: File.open(Rails.root.join("public/icon.png")), filename: "food.png")
      record(@expense, version)
      assert_match(/changed/, flash[:alert])
    end
    version = open_form(@expense)
    attempt = @expense.create_campsite_reimbursement!.attempts.create!(source: "paypal", method: "paypal",
      expense_date: @expense.expense_date, expense_description: @expense.description, amount_cents: 5670, status: "queued")
    assert_no_difference "CampsiteReimbursementAttempt.count" do
      CampsiteReimbursementAttempt::ACTIVE_STATUSES.each do |state|
        attempt.update!(status: state)
        assert_locked(@expense, version)
      end
      attempt.update!(status: "failed")
      record(@expense, version)
      assert_match(/changed/, flash[:alert])
      version = open_form(@expense)
      %w[withdrawn denied paid].each do |state|
        @expense.update!(status: state, denial_reason: ("Duplicate" if state == "denied"))
        assert_locked(@expense, version)
        assert_equal state, @expense.reload.status
      end
    end
  end

  test "a manual record preserves a failed attempt and blocks an old automated review" do
    @member.create_payout_destination!(wallet: "paypal", identifier: "test@example.com", confirmed_at: Time.current)
    with_paypal_env do
      payment = CampsiteReimbursementPayment.new(@expense, @admin)
      failed = payment.queue!(payment.review.last)
      failed.update!(status: "failed")
      old_token = payment.review.last
      assert_no_enqueued_jobs do
        record(@expense, open_form(@expense))
        post send_payout_admin_reimbursement_request_path(@expense), params: { payout_review_token: old_token }
      end
      assert_equal %w[succeeded failed], @expense.reload.campsite_reimbursement.attempts.pluck(:status)
      assert @expense.paid?
    end
  end

  test "all campsite checks are required and a paid reservation keeps its ledger when added to a trip" do
    request = reservation
    assert_no_difference "CampsiteReimbursementAttempt.count" do
      assert_locked(request, "forged")
      confirm(request)
      old = open_form(request)
      request.update!(field_confirmations: {})
      assert_locked(request, old)
    end
    confirm(request)
    record(request, open_form(request))
    assert request.reload.paid?
    attempt = request.reimbursement_attempt
    assert_equal 7325, attempt.amount_cents
    assert_equal @member, attempt.recipient
    site = link_to_trip(request)
    assert_equal attempt, site.reload.reimbursement_attempt
    assert_nil request.reload.campsite_reimbursement
    assert request.paid?
  end

  test "a linked campsite uses its own ledger and rejects changes to the link, campsite or recipient" do
    @admin.roles = [ roles(:platform_admin) ]
    request = reservation
    confirm(request)
    old = open_form(request)
    site = link_to_trip(request)
    assert_no_difference "CampsiteReimbursementAttempt.count" do
      record(request, old)
      assert_match(/changed/, flash[:alert])
      version = open_form(request)
      site.update!(site_number: "A27")
      record(request, version)
      assert_match(/changed/, flash[:alert])
      site.update!(registered_by: @admin)
      assert_locked(request, version)
      site.update!(registered_by: @member, registration_fee_cents: 9000)
      assert_locked(request, version)
    end
    site.update!(registration_fee_cents: 7325)
    version = open_form(request)
    record(request, version)
    assert request.reload.paid?
    assert_nil request.campsite_reimbursement
    assert_equal 7325, site.reload.reimbursement_attempt.amount_cents
    assert_equal @member, site.reimbursement_attempt.recipient
    assert_no_difference("CampsiteReimbursementAttempt.count") { assert_locked(request, version) }
  end

  private

  def create_admin(name, *slugs)
    User.create!(first_name: name, last_name: "Sender", password: "password", roles: slugs.map { |slug| roles(slug) })
  end

  def open_form(request)
    get edit_admin_reimbursement_request_path(request)
    assert_response :success
    assert_select "button", text: "Record manual reimbursement", count: 1
    assert_select ".finance-payment > small", text: /No money will be sent/, count: 0
    assert_select ".request-manual-reimbursement dialog strong", text: "No money will be sent."
    css_select("input[name=manual_version]").sole["value"]
  end

  def record(request, version, **values)
    fields = { registration_reimbursed_by_id: @payer.id, registration_reimbursement_method: "other",
      registration_reimbursed_at: "2026-07-04", registration_reimbursement_notes: "Club funds", manual_reference: "REF-35" }
    patch record_manual_reimbursement_admin_reimbursement_request_path(request),
      params: { manual_version: version, manual_reimbursement: fields.merge(values) }
  end

  def assert_locked(request, version)
    get edit_admin_reimbursement_request_path(request)
    assert_select ".request-manual-reimbursement", count: 0
    record(request, version)
    assert_redirected_to edit_admin_reimbursement_request_path(request)
  end

  def reservation
    trip = trips(:yosemite)
    @member.reimbursement_requests.create!(campground: campgrounds(:hidden_valley), campsite_number: "A26",
      fees_paid: "73.25", arrival_date: trip.start_date, checkout_date: trip.end_date)
  end

  def confirm(request)
    request.update!(field_confirmations: request.review_fields.index_with { @admin.id })
  end

  def link_to_trip(request)
    site = request.build_trip_campsite
    site.assign_attributes(trip: trips(:yosemite), participant_capacity: 6, car_capacity: 2)
    request.with_lock { assert request.add_campsite_to_trip(site, created_by: @admin) }
    site
  end
end

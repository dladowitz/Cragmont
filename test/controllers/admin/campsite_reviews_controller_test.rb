require "test_helper"

class Admin::CampsiteReviewsControllerTest < ActionDispatch::IntegrationTest
  setup do
    @staff = users(:alex)
    @member = users(:sam)
    @member.create_payout_destination!(wallet: "venmo", identifier: "synthetic-wallet", confirmed_at: Time.current)
    @trip = trips(:yosemite)
    @trip.update!(campsite_coordinator: nil)
    @reservation = @member.reimbursement_requests.create!(campground: campgrounds(:hidden_valley), campsite_number: "N82",
      arrival_date: @trip.start_date, checkout_date: @trip.end_date, fees_paid: "84.25")
    @expense = @member.reimbursement_requests.create!(request_type: "club_expense", expense_date: @trip.start_date,
      description: "Sample club dinner", fees_paid: "10.55")
    [ @reservation, @expense ].each do |record|
      record.receipts.attach(io: File.open(Rails.root.join("public/icon.png")), filename: "sample.png")
    end
    @receipt = @reservation.receipts_attachments.sole
    @row = "#reimbursement_request_#{@reservation.id}"
    @checks = ReimbursementRequest::REVIEW_FIELDS.index_with { "1" }
  end

  test "only trip reviewers can see the reservation, read its receipts and save checks" do
    get admin_campsite_reviews_path
    assert_redirected_to new_session_path
    [ :super_admin, :trip_admin, :platform_admin ].each do |role|
      sign_in_with(role)
      get admin_campsite_reviews_path
      assert_response :success
      assert_select ".admin-nav a[href=?][aria-current=page]", admin_campsite_reviews_path, "Campsite Review"
      groups = css_select(".admin-nav > details").to_h { |group| [ group.at_css("summary").text, group ] }
      assert groups.fetch("Trips").at_css("a[href='#{admin_campsite_reviews_path}']")
      if role == :platform_admin
        assert_equal %w[Trips Club Finances Support Backend], groups.keys
        assert groups.fetch("Finances").at_css("a[href='#{admin_reimbursement_requests_path}']")
      else
        assert_not groups.key?("Finances")
      end
      assert_select "tbody tr", count: 1
      assert_select "#{@row} td", text: "$84.25"
      assert_select "#reimbursement_request_#{@expense.id}", count: 0
      assert_select ".requester-account, .request-manual-reimbursement", count: 0
      get edit_admin_campsite_review_path(@reservation)
      assert_response :success
      assert_select ".confirmation-row input[type=checkbox]", count: 7
      assert_select "img[src=?]", receipt_admin_campsite_review_path(@reservation, @receipt)
      assert_select ".requester-account, .reimbursement-shortcuts, .request-manual-reimbursement", count: 0
      assert_select ".campsite-review-denial button", text: "Deny reimbursement"
      assert_select ".denial-modal form[action=?] textarea[required]", deny_admin_campsite_review_path(@reservation)
      assert_not_includes response.body, "synthetic-wallet"
      get receipt_admin_campsite_review_path(@reservation, @receipt)
      assert_response :success
      assert_includes response.headers["Cache-Control"], "no-store"
      get receipt_admin_campsite_review_path(@reservation, @expense.receipts_attachments.sole)
      assert_response :not_found
      get receipt_admin_campsite_review_path(@expense, @expense.receipts_attachments.sole), as: :json
      assert_response :forbidden
      get edit_admin_campsite_review_path(@expense), as: :json
      assert_response :forbidden
      patch admin_campsite_review_path(@expense), params: { version: @expense.review_version, review_changes: @checks }, as: :json
      assert_response :forbidden
      patch admin_campsite_review_path(@reservation), params: { version: @reservation.reload.review_version, review_changes: { user: "1" } }
      assert_redirected_to admin_campsite_reviews_path
      assert @reservation.reload.confirmed_fields.include?("user")
      next if role == :platform_admin

      [ admin_reimbursement_requests_path, edit_admin_reimbursement_request_path(@reservation),
        receipt_admin_reimbursement_request_path(@reservation, @receipt), review_payout_admin_reimbursement_request_path(@reservation) ].each do |path|
        get path, as: :json
        assert_response :forbidden
      end
      patch deny_admin_reimbursement_request_path(@reservation), params: { version: @reservation.review_version, denial_reason: "No" }, as: :json
      assert_response :forbidden
      patch record_manual_reimbursement_admin_reimbursement_request_path(@reservation), as: :json
      assert_response :forbidden
    end

    [ :finance_admin, :technical_admin ].each do |role|
      sign_in_with(role)
      [ admin_campsite_reviews_path, edit_admin_campsite_review_path(@reservation),
        receipt_admin_campsite_review_path(@reservation, @receipt), new_admin_reimbursement_request_campsite_path(@reservation) ].each do |path|
        get path, as: :json
        assert_response :forbidden
      end
      patch admin_campsite_review_path(@reservation), params: { version: @reservation.review_version, review_changes: @checks }, as: :json
      assert_response :forbidden
    end
    assert_not @reservation.reload.confirmed?
    assert @reservation.pending?
    assert_empty @expense.reload.field_confirmations
  end

  test "confirmation releases a single record to finance and edits move it back without a new approval" do
    sign_in_with(:trip_admin, :finance_admin)
    @reservation.update!(field_confirmations: @checks.except("fees_paid").merge("location" => @staff.id))
    assert_work("needs_review", 1)
    assert_work("needs_trip", 0)
    assert_finance(1)
    get admin_reimbursement_requests_path(status: "all")
    assert_select "#{@row} small", text: "Awaiting campsite review"
    assert_select "#{@row} a, #{@row} button", text: /Confirm Campsite|Add to trip|Record manual|Review & Send/, count: 0
    get edit_admin_reimbursement_request_path(@reservation)
    assert_select "button", text: "Deny Reimbursement"
    assert_select ".confirmation-row, [name^=review_changes]", count: 0
    patch admin_reimbursement_request_path(@reservation), params: { version: @reservation.review_version, review_changes: @checks }
    assert_response :forbidden
    version = @reservation.review_version
    assert_no_difference [ "ReimbursementRequest.count", "Campsite.count", "CampsiteReimbursementAttempt.count" ] do
      patch admin_campsite_review_path(@reservation), params: { version: version, review_changes: @checks }
      assert_redirected_to admin_campsite_reviews_path
    end
    assert_work("needs_review", 0)
    assert_work("needs_trip", 1)
    assert_select "#{@row} a", text: "Add to trip"
    assert_finance(2)
    assert_select "#{@row} a", text: "View details to pay or record reimbursement"
    get edit_admin_reimbursement_request_path(@reservation)
    assert_select "button", text: "Record manual reimbursement"
    patch admin_campsite_review_path(@reservation), params: { version: version, review_changes: { user: "0" } }
    assert @reservation.reload.confirmed?
    manual_version = @reservation.manual_reimbursement_version
    log_in_as @member
    patch reimbursement_path(@reservation), params: { version: @reservation.review_version, reimbursement_request: { fees_paid: "90.40" } }
    assert_empty @reservation.reload.confirmed_fields
    sign_in_with(:platform_admin)
    assert_work("needs_review", 1)
    assert_finance(1)
    patch record_manual_reimbursement_admin_reimbursement_request_path(@reservation), params: { manual_version: manual_version,
      manual_reimbursement: { registration_reimbursed_by_id: @staff.id, registration_reimbursement_method: "other", registration_reimbursed_at: Date.current.iso8601 } }
    assert_nil @reservation.reload.campsite_reimbursement
    assert @reservation.pending?
  end

  test "payment and trip assignment work in either order with a single payment ledger" do
    sign_in_with(:platform_admin)
    @reservation.update!(field_confirmations: @checks)
    second = @reservation.dup
    second.update!(campsite_number: "N83")
    [ @reservation, second ].each_with_index do |record, index|
      assert_difference "CampsiteReimbursementAttempt.count", 1 do
        pay(record) if index.zero?
        get admin_campsite_reviews_path(status: "needs_trip")
        assert_select "#reimbursement_request_#{record.id} a", text: "Add to trip"
        version = record.reload.review_version
        params = { version: version, campsite: { trip_id: @trip.id, participant_capacity: 6, car_capacity: 2, site_number: record.campsite_number } }
        assert_difference "Campsite.count", 1 do
          2.times { post admin_reimbursement_request_campsite_path(record), params: params }
        end
        get admin_campsite_reviews_path
        assert_select "#reimbursement_request_#{record.id}", count: 0
        if index == 1
          assert_finance(2)
          pay(record.reload)
        end
        assert record.reload.paid?
        assert record.campsite.registration_reimbursed?
        assert_nil record.campsite_reimbursement
        assert_equal 8425, record.campsite.reimbursement_attempt.amount_cents
        assert_finance(index.zero? ? 2 : 1)
        get admin_reimbursement_requests_path(status: "paid")
        assert_select "#reimbursement_request_#{record.id} a", text: "View details"
        get edit_admin_reimbursement_request_path(record)
        assert_select "button", text: "Reimbursement Details"
        assert_select "button", text: "Record manual reimbursement", count: 0
      end
    end
  end

  test "closed or linked requests leave review and a payment in progress locks the checklist" do
    sign_in_with(:platform_admin)
    @reservation.update!(field_confirmations: @checks)
    version = @reservation.review_version
    attempt = @reservation.create_campsite_reimbursement!.attempts.create!(source: "paypal", method: "venmo",
      status: "processing", amount_cents: 8425, trip_name: "Reservation", site_label: "N82")
    get edit_admin_campsite_review_path(@reservation)
    assert_select ".confirmation-row input[type=checkbox][disabled]", count: 7
    assert_select "input[type=submit], .requester-account, .request-manual-reimbursement", count: 0
    patch admin_campsite_review_path(@reservation), params: { version: version,
      reimbursement_request: { fees_paid: "120" }, review_changes: { user: "0" } }
    assert_equal 8425, @reservation.reload.registration_fee_cents
    assert @reservation.confirmed?
    patch deny_admin_campsite_review_path(@reservation), params: { version: version, denial_reason: "Duplicate" }, as: :json
    assert_response :forbidden
    assert @reservation.reload.pending?
    attempt.update!(status: "failed")
    [ { status: "denied", denial_reason: "Duplicate" }, { status: "withdrawn" },
      { status: "pending", campsite: campsites(:yosemite_a) } ].each do |change|
      @reservation.update!(change)
      assert_work("all", 0)
      get edit_admin_campsite_review_path(@reservation), as: :json
      assert_response :forbidden
      get receipt_admin_campsite_review_path(@reservation, @receipt), as: :json
      assert_response :forbidden
      patch admin_campsite_review_path(@reservation), params: { version: @reservation.review_version, review_changes: { user: "0" } }, as: :json
      assert_response :forbidden
      assert @reservation.reload.confirmed?
    end
  end

  test "handoff copy follows validated pending confirmations and never paid corrections" do
    sign_in_with(:trip_admin)
    path = admin_campsite_review_path(@reservation)
    edit_path = edit_admin_campsite_review_path(@reservation)
    action = "Save and send to finance for reimbursement"
    get edit_path
    assert_select "button[type=submit]", text: "Save progress"
    patch path, params: { version: @reservation.review_version, review_changes: @checks.except("user") }
    assert_equal "Campsite review saved.", flash[:notice]
    assert_not @reservation.reload.confirmed?
    patch path, params: { version: @reservation.review_version, review_changes: @checks, reimbursement_request: { fees_paid: "-1" } }
    assert_response :unprocessable_entity
    assert_select ".form-errors"
    assert_select "button[type=submit]", text: action
    assert_not @reservation.reload.confirmed?
    assert_no_difference [ "Campsite.count", "CampsiteReimbursementAttempt.count" ] do
      patch path, params: { version: @reservation.review_version, review_changes: @checks }
      assert_match(/ready for reimbursement in Finance/, flash[:notice])
    end
    assert @reservation.reload.pending?
    assert @reservation.confirmed?
    @reservation.paid!
    get edit_path
    assert_select "input[type=submit][value='Save changes']"
    assert_not_includes response.body, action
  end

  test "a filtered review count covers every page and excludes other work" do
    sign_in_with(:trip_admin)
    50.times { @reservation.dup.save! }
    complete = @reservation.dup
    complete.update!(field_confirmations: @checks)
    get admin_campsite_reviews_path(status: "needs_review")
    assert_select "select + output", text: "51 requests"
    assert_select "tbody tr", count: 50
    path = admin_campsite_reviews_path(status: "needs_review", page: 2)
    assert_select "nav.pagination a[href=?]", path, "Next"
    get path
    assert_select "select + output", text: "51 requests"
    assert_select "tbody tr", count: 1
    assert_work("needs_trip", 1)
  end

  test "only finance coordinators can review within assigned trip dates and cannot move outside them" do
    @trip.update!(campsite_coordinator: @staff)
    sign_in_with
    get admin_campsite_reviews_path, as: :json
    assert_response :forbidden
    sign_in_with(:finance_admin)
    assert_work("all", 1)
    patch admin_campsite_review_path(@reservation), params: { version: @reservation.review_version,
      reimbursement_request: { checkout_date: @trip.end_date.tomorrow }, review_changes: @checks }, as: :json
    assert_response :forbidden
    assert_equal @trip.end_date, @reservation.reload.checkout_date
    assert_not @reservation.confirmed?
    @reservation.update!(checkout_date: @trip.end_date.tomorrow)
    assert_work("all", 0)
    get receipt_admin_campsite_review_path(@reservation, @receipt), as: :json
    assert_response :forbidden
    get edit_admin_campsite_review_path(@reservation), as: :json
    assert_response :forbidden
  end

  test "global reviewers can deny before confirmation without saving any corrections" do
    [ :trip_admin, :super_admin, :platform_admin ].each do |role|
      sign_in_with(role)
      record = @reservation.dup
      record.save!
      path = deny_admin_campsite_review_path(record, status: "needs_review", page: 2)
      version = record.review_version
      patch path, params: { version: version, denial_reason: "  " }
      assert_response :unprocessable_entity
      assert_select "dialog .form-errors", text: /Denial reason/
      assert_select "[data-modal-open-value] dialog.denial-modal"
      assert record.reload.pending?
      patch path, params: { version: version, denial_reason: "  Duplicate booking  ", denied_by_id: @member.id,
        review_changes: @checks, reimbursement_request: { fees_paid: "123" } }
      assert_redirected_to admin_campsite_reviews_path(status: "needs_review", page: 2)
      assert record.reload.denied?
      assert_equal @staff, record.denied_by
      assert_predicate record.denied_at, :present?
      assert_equal "Duplicate booking", record.denial_reason
      assert_empty record.confirmed_fields
      assert_equal 8425, record.registration_fee_cents
      patch path, params: { version: version, denial_reason: "Replaced" }, as: :json
      assert_response :forbidden
      assert_equal "Duplicate booking", record.reload.denial_reason
      assert_work("all", 1)
      assert_not record.manual_reimbursement_available?
      log_in_as @member
      get reimbursement_path(record)
      assert_select ".denial-reason", text: "Duplicate booking"
    end
  end

  test "club denial rejects scoped coordinators, stale reviews, expenses and protected states" do
    path = deny_admin_campsite_review_path(@reservation)
    fields = { version: @reservation.review_version, denial_reason: "Duplicate" }
    @trip.update!(campsite_coordinator: @staff)
    [ :finance_admin, :technical_admin ].each do |role|
      sign_in_with(role)
      if role == :finance_admin
        get edit_admin_campsite_review_path(@reservation)
        assert_response :success
        assert_select ".denial-modal", count: 0
      end
      patch path, params: fields, as: :json
      assert_response :forbidden
    end
    sign_in_with(:trip_admin)
    patch deny_admin_campsite_review_path(@expense), params: fields.merge(version: @expense.review_version), as: :json
    assert_response :forbidden
    patch admin_campsite_review_path(@reservation), params: { version: fields[:version], reimbursement_request: { fees_paid: "-1" } }
    assert_response :unprocessable_entity
    assert_select ".denial-modal .expense-description", text: /\$84\.25/
    @reservation.update!(fees_paid: "85")
    patch path, params: fields
    assert_redirected_to admin_campsite_reviews_path
    assert @reservation.reload.pending?
    [ { status: "paid" }, { status: "withdrawn" }, { status: "pending", campsite: campsites(:yosemite_a) } ].each do |change|
      @reservation.update!(change)
      patch path, params: fields.merge(version: @reservation.review_version), as: :json
      assert_response :forbidden
      assert_nil @reservation.reload.denied_at
    end
  end

  private

  def sign_in_with(*roles_to_grant)
    @staff.roles = roles_to_grant.map { |slug| roles(slug) }
    log_in_as @staff
  end

  def assert_work(status, count)
    get admin_campsite_reviews_path(status: status)
    assert_response :success
    assert_select "select#status + output", text: "#{count} #{"request".pluralize(count)}"
    assert_select "tbody tr", count: count
  end

  def assert_finance(count)
    get admin_reimbursement_requests_path
    assert_response :success
    assert_select "select#status + output", text: "#{count} #{"request".pluralize(count)}"
    assert_select "tbody tr", count: count
    assert_select "a", text: /Add to trip|Confirm Campsite|Edit Campsite/, count: 0
  end

  def pay(record)
    patch record_manual_reimbursement_admin_reimbursement_request_path(record), params: {
      manual_version: record.manual_reimbursement_version, manual_reimbursement: { registration_reimbursed_by_id: @staff.id,
        registration_reimbursement_method: "other", registration_reimbursed_at: Date.current.iso8601 }
    }
    assert record.reload.paid?
  end
end

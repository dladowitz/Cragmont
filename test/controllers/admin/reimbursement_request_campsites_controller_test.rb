require "test_helper"

class Admin::ReimbursementRequestCampsitesControllerTest < ActionDispatch::IntegrationTest
  setup do
    @trip = trips(:yosemite)
    @submission = users(:sam).reimbursement_requests.create!(campground: campgrounds(:hidden_valley),
      arrival_date: @trip.start_date, checkout_date: @trip.end_date, campsite_number: "007B",
      registration_number: "REG-35", fees_paid: "73.25")
    @submission.update!(field_confirmations: ReimbursementRequest::REVIEW_FIELDS.index_with { users(:alex).id })
    @new_path = new_admin_reimbursement_request_campsite_path(@submission)
    @path = admin_reimbursement_request_campsite_path(@submission)
    users(:alex).roles = [ roles(:platform_admin) ]
    log_in_as(users(:alex))
  end

  test "fresh campsite capacities are editable and retries retain the submitted values" do
    get @new_path
    assert_select "#campsite_participant_capacity[required][value='6']:not([readonly])"
    assert_select "#campsite_car_capacity[required][value='2']:not([readonly])"
    submit(participant_capacity: 9, car_capacity: "")
    assert_response :unprocessable_entity
    assert_select "#campsite_participant_capacity[value='9']"
    assert_select "#campsite_car_capacity[value]:not([value=''])", count: 0
  end

  test "flagging a campground leaves already reviewed older requests available for trip linking" do
    @submission.update!(campsite_number: nil, registration_number: nil)
    @submission.campground.update!(recreation_gov: true)
    assert @submission.reload.confirmed?
    assert_difference("Campsite.count") { submit }
    assert @submission.reload.campsite
    assert @submission.pending?
  end

  test "a member correction prevents adding a campsite from a stale trip form even after another review" do
    get @new_path
    version = css_select("input[name=version]").first["value"]
    log_in_as(@submission.user)
    patch reimbursement_path(@submission), params: { version: version, reimbursement_request: { campsite_number: "20" } }
    assert_empty @submission.reload.field_confirmations
    @submission.update!(field_confirmations: @submission.review_fields.index_with { users(:alex).id })
    log_in_as(users(:alex))
    assert_no_difference "Campsite.count" do
      post @path, params: { version: version, campsite: { trip_id: @trip.id, participant_capacity: 6, car_capacity: 2, site_number: "007B" } }
    end
    assert_redirected_to admin_campsite_reviews_path
    assert_match(/changed/, flash[:alert])
    assert_nil @submission.reload.campsite
  end

  test "request details are authoritative and a campsite can only be created once" do
    get @new_path, params: { status: "all", page: 2 }
    assert_response :success
    assert_select "option[value='#{@trip.id}']", text: /Yosemite Valley Spring/
    assert_select "input[value='007B']"
    path = new_admin_reimbursement_request_trip_path(@submission, status: "all", page: 2, version: @submission.review_version)
    assert_select ".trip-assignment-options a[href=?]", path, text: "Create trip and add campsite"
    assert_select "a[href='#{admin_campsite_reviews_path(status: "all", page: 2)}']", text: "Cancel"
    assert_difference "Campsite.count", 1 do
      submit(registered_by_id: users(:alex).id, registration_fee: 0, campground_id: campgrounds(:upper_pines).id)
    end
    site = @submission.reload.campsite
    assert_redirected_to admin_trip_path(@trip, anchor: "admin-campsite-#{site.id}")
    assert_equal @trip, site.trip
    assert_equal @submission.user, site.registered_by
    assert_equal @submission.campground, site.campground
    assert_equal "REG-35", site.registration_number
    assert_equal 7325, site.registration_fee_cents
    assert_equal @submission.arrival_date, site.arrival_date
    assert_equal @submission.checkout_date, site.checkout_date
    assert_equal 2, site.parking_spots.count
    assert @submission.pending?
    assert_nil site.campsite_reimbursement
    assert_no_difference("Campsite.count") { submit }
    get admin_reimbursement_requests_path
    assert_select "a", text: "View campsite", count: 0
    assert_select "a", text: "Review & Send Reimbursement", count: 0
    assert_select "a", text: "Add to trip", count: 0
  end

  test "a paid request carries its payment history onto the trip without a second payout" do
    payment = CampsiteReimbursementPayment.new(@submission, users(:alex))
    payment.record_manual!(version: @submission.reload.manual_reimbursement_version, sender_id: users(:alex).id, method: "other", date: Date.current.to_s, notes: nil, reference: "123")
    attempt = @submission.reload.reimbursement_attempt
    assert @submission.paid?
    get admin_campsite_reviews_path(status: "needs_trip")
    assert_select "a", text: "Edit Campsite Details"
    get edit_admin_campsite_review_path(@submission)
    assert_select "#reimbursement_request_registration_number:not([disabled])"
    assert_select "button", text: "Deny Reimbursement", count: 0
    patch deny_admin_reimbursement_request_path(@submission), params: { version: @submission.review_version, denial_reason: "Duplicate" }
    assert @submission.reload.paid?

    path = admin_campsite_review_path(@submission)
    assert_no_difference "CampsiteReimbursementAttempt.count" do
      patch path, params: { version: @submission.review_version, reimbursement_request: { registration_number: "REG-36", fees_paid: "75" } }
      assert_equal "REG-36", @submission.reload.registration_number
      assert @submission.paid?
      assert @submission.confirmed?
      assert_equal 7325, attempt.reload.amount_cents
      submit
      site = @submission.reload.campsite
      assert_equal "REG-36", site.registration_number
      get edit_admin_reimbursement_request_path(@submission)
      assert_select ".reimbursement-details dd", text: "REG-36"
      patch path, params: { version: @submission.review_version, reimbursement_request: { registration_number: "REG-37" } }
      assert_equal "REG-36", @submission.reload.registration_number
      assert_equal "REG-36", site.reload.registration_number
      assert_equal attempt, site.reimbursement_attempt
      assert site.registration_reimbursed?
      assert_raises(CampsiteReimbursementPayment::Unavailable) do
        CampsiteReimbursementPayment.new(site, users(:alex)).review
      end
    end
  end

  test "removing an empty paid campsite returns its payout to the editable request" do
    submit
    site = @submission.reload.campsite
    payment = CampsiteReimbursementPayment.new(site, users(:alex))
    payment.record_manual!(version: site.manual_reimbursement_version, sender_id: users(:alex).id, method: "other", date: Date.current.to_s, notes: nil, reference: "123")
    attempt = site.reload.reimbursement_attempt
    signup = create_campsite_signup!(campsite: site, user: users(:sam))
    assert_no_difference "Campsite.count" do
      delete admin_trip_campsite_path(@trip, site)
    end
    assert_match(/participants signed up/, flash[:alert])
    assert_equal site, @submission.reload.campsite
    assert_equal attempt, site.reload.reimbursement_attempt
    signup.destroy!

    get edit_admin_trip_campsite_path(@trip, site)
    assert_select "dialog p", text: /payment history will be kept/
    assert_no_difference "CampsiteReimbursementAttempt.count" do
      assert_difference "Campsite.count", -1 do
        delete admin_trip_campsite_path(@trip, site)
      end
      assert_nil @submission.reload.campsite
      assert @submission.paid?
      assert @submission.reviewable?
      assert @submission.confirmed?
      assert_equal attempt, @submission.reimbursement_attempt
      assert_equal "123", attempt.reload.manual_reference
      assert_raises(CampsiteReimbursementPayment::Unavailable) do
        CampsiteReimbursementPayment.new(@submission, users(:alex)).review
      end
      get admin_campsite_reviews_path(status: "needs_trip")
      assert_select "a", text: "Edit Campsite Details"
      assert_select "a", text: "Review & Send Reimbursement", count: 0
      submit
      assert_equal attempt, @submission.reload.campsite.reimbursement_attempt
      assert @submission.paid?
    end
  end

  test "assigned finance coordinators can select their trip but cannot create a new one" do
    @trip.update!(campsite_coordinator: users(:alex))
    users(:alex).roles = [ roles(:finance_admin) ]
    get @new_path
    assert_response :success
    assert_select "option[value=?]", @trip.id
    assert_select "a", text: "Create trip and add campsite", count: 0
    get new_admin_reimbursement_request_trip_path(@submission, version: @submission.review_version), as: :json
    assert_response :forbidden
  end

  test "when no trip covers the dates only confirmed requests offer the trip and campsite form" do
    @submission.update!(checkout_date: @trip.end_date.tomorrow)
    get @new_path, params: { status: "all", page: 2 }
    assert_select "a[href='#{admin_campsite_reviews_path(status: "all", page: 2)}']", text: "Back to requests"
    path = new_admin_reimbursement_request_trip_path(@submission, status: "all", page: 2, version: @submission.review_version)
    assert_select "a[href='#{path}']", text: "Create trip and add campsite"
    @submission.update!(field_confirmations: {})
    get @new_path
    assert_select "a", text: "Create trip and add campsite", count: 0
    assert_select "a", text: "Confirm Campsite Details"
  end

  test "published and draft trips are labeled and adding a campsite keeps a draft unpublished" do
    draft = trips(:jtree)
    draft.update_columns(start_date: @trip.start_date, end_date: @trip.end_date)
    get @new_path
    assert_select "option[value='#{@trip.id}']", text: /Published/
    assert_select "option[value='#{draft.id}']", text: /Draft/
    assert_difference("Campsite.count") { submit(trip_id: draft.id) }
    assert_equal draft, @submission.reload.campsite.trip
    assert draft.reload.draft?
    assert @submission.pending?
  end

  test "archived, deleted, non-camping and out-of-range trips are ineligible" do
    assert_no_difference "Campsite.count" do
      [ { status: "archived" }, { deleted_at: Time.current },
        { trip_type: "day_trip" }, { start_date: @trip.start_date.tomorrow }, { end_date: @trip.end_date.yesterday }
      ].each do |change|
        original = @trip.attributes.slice(*change.keys.map(&:to_s))
        @trip.update_columns(change)
        get @new_path
        assert_select "select", count: 0
        submit
        assert_response :unprocessable_entity
        @trip.update_columns(original)
      end
    end
  end

  test "finance coordinators are restricted to their own trips" do
    log_in_as(users(:sam))
    assign_role(users(:sam), "finance_admin")
    assert_no_difference "Campsite.count" do
      submit
      assert_redirected_to root_path
      trips(:jtree).update!(campsite_coordinator: users(:sam))
      get @new_path
      assert_redirected_to root_path
      submit
      assert_redirected_to root_path
    end
    @trip.update!(campsite_coordinator: users(:sam))
    assert_difference("Campsite.count") { submit }
  end

  test "invalid capacities, overlapping sites and closed requests cannot create a campsite" do
    campsites(:yosemite_a).update!(campground: @submission.campground)
    assert_no_difference "Campsite.count" do
      submit(participant_capacity: 51)
      assert_response :unprocessable_entity
      submit(site_number: " a12 ")
      assert_select ".form-errors", text: /already on the trip/
      %w[paid denied].each do |status|
        @submission.update!(status: status, denial_reason: ("Duplicate reservation" if status == "denied"))
        submit
        assert_redirected_to admin_campsite_reviews_path
      end
    end
  end

  test "partial review blocks adding and linked payouts even with direct submissions" do
    @submission.update!(field_confirmations: @submission.field_confirmations.except("fees_paid"))
    assert_no_difference("Campsite.count") { submit }
    assert_response :unprocessable_entity
    assert_select ".form-errors", text: /Confirm every request field/
    path = admin_campsite_review_path(@submission)
    patch path, params: { version: @submission.review_version, review_changes: { fees_paid: "1" } }
    assert @submission.reload.confirmed?
    assert_difference("Campsite.count") { submit }
    payment = CampsiteReimbursementPayment.new(@submission.reload.campsite, users(:alex))
    # Older requests may have been linked before the checklist was required.
    @submission.update!(field_confirmations: @submission.field_confirmations.except("fees_paid"))
    assert_match(/all fields confirmed/, assert_raises(CampsiteReimbursementPayment::Unavailable) { payment.queue!("invalid") }.message)
    assert_raises(CampsiteReimbursementPayment::Unavailable) do
      payment.record_manual!(version: @submission.reload.manual_reimbursement_version, sender_id: users(:alex).id, method: "other", date: Date.current.iso8601, notes: "", reference: "")
    end
  end

  test "details distinguish the last confirming admin from the campsite creator" do
    @submission.update!(field_confirmations: {})
    path = admin_campsite_review_path(@submission)
    get edit_admin_campsite_review_path(@submission)
    assert_select ".confirmation-evidence > p + .confirmation-admins"
    assert_select ".confirmation-admins dt", text: "Fields last confirmed by:"
    assert_select ".confirmation-admins dt", text: "Campsite added to Trip by:"
    assert_select ".confirmation-admins dd", text: "No confirmations yet"
    assert_select ".confirmation-admins dd", text: "Not yet created"

    patch path, params: { version: @submission.review_version, review_changes: { user: "1" } }
    assert_equal users(:alex), @submission.reload.last_confirmed_by
    assign_role(users(:sam), "trip_admin")
    log_in_as(users(:sam))
    checks = ReimbursementRequest::REVIEW_FIELDS.index_with { "1" }
    patch path, params: { version: @submission.review_version, review_changes: checks }
    assert_equal users(:sam), @submission.reload.last_confirmed_by

    users(:alex).roles = [ roles(:platform_admin) ]
    log_in_as(users(:alex))
    patch path, params: { version: @submission.review_version, review_changes: checks }
    assert_equal users(:sam), @submission.reload.last_confirmed_by
    submit(participant_capacity: 51)
    assert_nil @submission.reload.campsite_created_by
    submit
    assert_equal users(:alex), @submission.reload.campsite_created_by
    get edit_admin_reimbursement_request_path(@submission)
    assert_select ".confirmation-admins", count: 0
    assert_select ".finance-request-status + .finance-attribution dt", text: "Confirmed by"
    assert_select ".finance-request-status + .finance-attribution dd", text: users(:sam).full_name
    assert_select ".finance-attribution + .finance-attribution dt", text: "Added to Trip by"
    assert_select ".finance-attribution + .finance-attribution dd", text: users(:alex).full_name
    assert_select ".finance-attribution", count: 2
  end

  test "linked requests are read-only even for trip managers and stale forms" do
    original_version = @submission.review_version
    submit
    site = @submission.reload.campsite
    edit_path = edit_admin_reimbursement_request_path(@submission)
    campsite_path = admin_trip_path(@trip, anchor: "admin-campsite-#{site.id}")
    get admin_reimbursement_requests_path
    assert_select "a[href='#{edit_path}?page=1&status=pending']", text: "View details to pay or record reimbursement"
    get edit_path
    assert_select ".confirmation-row, input[name^=review_changes]", count: 0
    assert_select ".confirmation-row .field input:not([disabled]), .confirmation-row select:not([disabled])", count: 0
    assert_select "input[type=submit][value=Save]", count: 0
    assert_select ".panel-header a, .finance-payment a, .finance-reservation-receipts a", text: "View Trip", count: 0
    assert_select ".finance-attribution dt a[href='#{campsite_path}']", text: "Trip", count: 1
    assert_select ".finance-attribution dd a", count: 0
    assert_select "a[href='#{edit_admin_trip_campsite_path(@trip, site)}']", count: 0

    [ original_version, @submission.review_version ].each do |version|
      patch admin_campsite_review_path(@submission), params: { version: version,
        reimbursement_request: { campsite_number: "008", fees_paid: "83.15" }, review_changes: { fees_paid: "0" } }
      assert_redirected_to root_path
      assert @submission.reload.confirmed?
      assert_equal "007B", @submission.campsite_number
      assert_equal "007B", site.reload.site_number
      assert_equal 7325, site.registration_fee_cents
    end

    patch admin_trip_campsite_path(@trip, site), params: { campsite: { site_number: "008", registration_fee: "83.15" } }
    assert_redirected_to admin_trip_path(@trip)
    assert_equal "008", site.reload.site_number
    assert_equal 8315, site.registration_fee_cents
    assert_equal "007B", @submission.reload.campsite_number
    assert @submission.confirmed?

    assign_role(users(:sam), "finance_admin")
    log_in_as(users(:sam))
    get edit_path
    assert_select ".finance-attribution dt a[href='#{campsite_path}']", text: "Trip"
    assert_select ".confirmation-row", count: 0
    patch admin_reimbursement_request_path(@submission), params: {
      version: @submission.review_version, review_changes: { fees_paid: "0" }
    }
    assert_response :forbidden
    assert @submission.reload.confirmed?
  end

  private

  def submit(overrides = {})
    fields = { trip_id: @trip.id, participant_capacity: 6, car_capacity: 2, site_number: "007B" }
    post @path, params: { version: @submission.reload.review_version, campsite: fields.merge(overrides) }
  end
end

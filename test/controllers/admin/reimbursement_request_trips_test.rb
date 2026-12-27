require "test_helper"

class Admin::ReimbursementRequestTripsTest < ActionDispatch::IntegrationTest
  setup do
    @admin = users(:alex)
    @admin.roles = [ roles(:platform_admin) ]
    log_in_as(@admin)
    @submission = users(:sam).reimbursement_requests.create!(campground: campgrounds(:hidden_valley),
      arrival_date: "2027-11-05", checkout_date: "2027-11-08", campsite_number: "007B",
      registration_number: "REG-35", fees_paid: "73.25",
      field_confirmations: ReimbursementRequest::REVIEW_FIELDS.index_with { @admin.id })
    @version = @submission.reload.review_version
    @trip_fields = { trip_type: "camping", name: "Desert weekend", location: "Joshua Tree", status: "draft",
      start_date: @submission.arrival_date.iso8601, end_date: @submission.checkout_date.iso8601 }
    @site_fields = { participant_capacity: 6, car_capacity: 2, notes: "Near the trail" }
  end

  test "the normal trip form shows the confirmed reservation and editable calendar dates without creating anything" do
    filters = { status: "all", page: 2 }
    assert_no_difference [ "Trip.count", "Campsite.count" ] do
      get new_admin_reimbursement_request_trip_path(@submission, **filters, version: @version)
      assert_response :success
      assert_select "form#admin-trip-form[action='#{admin_reimbursement_request_trip_path(@submission, filters)}']" do
        assert_select "input[name=version][value='#{@version}']"
        assert_select "#trip_trip_type[value=camping]"
        assert_select "#trip_name[required]:not([readonly]):not([disabled])[value=?]", @submission.campground.name
        assert_select "#trip_location[required]:not([readonly]):not([disabled])[value=?]", @submission.campground.location
        assert_select "#trip_start_date[value='2027-11-05']:not([readonly]):not([disabled])"
        assert_select "#trip_end_date[value='2027-11-08']:not([readonly]):not([disabled])"
        assert_select "#trip_status option[value=draft], #trip_status option[value=published]", count: 2
        assert_select "#trip_status option[value=archived]", count: 0
        assert_select ".trip-reservation" do
          assert_select "legend", text: "Campsite to be added"
          assert_select ".receipt-review-details" do
            assert_select "input, select, textarea", count: 0
          end
          assert_select "#campsite_participant_capacity[required], #campsite_car_capacity[required], #campsite_notes", count: 3
          assert_select "input[name^='trip[']", count: 0
          [ "Hidden Valley", "007B", "Nov 5, 2027", "Nov 8, 2027", users(:sam).full_name, "REG-35", "$73.25" ].each do |value|
            assert_select "strong", text: value
          end
        end
        assert_select "#campsite_site_number", count: 0
        assert_select ".trip-reservation + fieldset" do
          assert_select "legend", text: "Trip Basics"
          assert_select "#trip_start_date, #trip_end_date, #trip_name", count: 3
        end
        assert_select "legend", text: "Campsite setup", count: 0
        assert_select "input[type=submit][value='Create trip and add campsite']"
        assert_select "a[href='#{admin_campsite_reviews_path(filters)}']", text: "Cancel"
      end
      get new_admin_trip_path(trip_type: "camping")
      assert_select "form#admin-trip-form[action='#{admin_trips_path}']"
      assert_select ".trip-reservation, #campsite_participant_capacity, input[name=version]", count: 0
      assert_select "#trip_status option[value=archived]"
    end
  end

  test "a longer trip keeps the displayed campsite, its dates, and all confirmed details authoritative exactly once" do
    assert_difference [ "Trip.count", "Campsite.count" ], 1 do
      assert_no_difference "CampsiteReimbursementAttempt.count" do
        submit(trip: { start_date: "2027-11-03", end_date: "2027-11-10" }, site: {
          campground_id: campgrounds(:upper_pines).id, trip_id: trips(:yosemite).id, registered_by_id: @admin.id,
          site_number: "9", arrival_date: "2027-11-04", checkout_date: "2027-11-09", registration_number: "OTHER", registration_fee_cents: 1
        })
      end
    end
    site = @submission.reload.campsite
    assert_redirected_to admin_trip_path(site.trip, anchor: "admin-campsite-#{site.id}")
    assert site.trip.draft?
    assert site.trip.camping?
    assert_equal [ "2027-11-03", "2027-11-10" ], [ site.trip.start_date, site.trip.end_date ].map(&:iso8601)
    assert_equal [ @submission.arrival_date, @submission.checkout_date ], [ site.arrival_date, site.checkout_date ]
    assert_equal [ @submission.campground, "007B", @submission.user ], [ site.campground, site.site_number, site.registered_by ]
    assert_equal [ "REG-35", 7325 ], [ site.registration_number, site.registration_fee_cents ]
    assert_equal [ 6, 2, "Near the trail" ], [ site.participant_capacity, site.parking_spots.count, site.notes ]
    assert_equal @admin, @submission.campsite_created_by
    get edit_admin_reimbursement_request_path(@submission)
    assert_select ".finance-attribution dt", text: "Added to Trip by"
    assert_select ".finance-attribution dd", text: @admin.full_name
    assert @submission.pending?
    assert @submission.confirmed?
    assert_no_difference [ "Trip.count", "Campsite.count" ] do
      submit
      assert_redirected_to admin_campsite_reviews_path
      submit(version: @submission.review_version)
      assert_redirected_to admin_campsite_reviews_path
    end
  end

  test "trip and campsite errors keep the form and fields without orphaning records" do
    assert_no_difference [ "Trip.count", "Campsite.count", "CampsiteParkingSpot.count" ] do
      [ { name: "" }, { location: "" }, { start_date: "2027-11-06" }, { end_date: "2027-11-07" }, {} ].each do |change|
        submit(trip: change, site: change.empty? ? { participant_capacity: 51 } : {})
        assert_response :unprocessable_entity
        assert_select ".form-errors"
        assert_select "#admin-trip-form[action='#{admin_reimbursement_request_trip_path(@submission)}']"
        assert_select "#trip_start_date[value='#{change.fetch(:start_date, "2027-11-05")}']"
        assert_select "#trip_end_date[value='#{change.fetch(:end_date, "2027-11-08")}']"
        assert_equal change.fetch(:name, @trip_fields[:name]), css_select("#trip_name").sole["value"].to_s
        assert_equal change.fetch(:location, @trip_fields[:location]), css_select("#trip_location").sole["value"].to_s
        assert_select ".trip-reservation strong", text: "007B"
        assert_select "#campsite_notes", text: "Near the trail"
        assert_select "input[name=version][value='#{@version}']"
        assert_nil @submission.reload.campsite
      end
    end
    assert_difference [ "Trip.count", "Campsite.count" ], 1 do
      submit(trip: { status: "published" })
    end
    assert @submission.reload.campsite.trip.published?
  end

  test "absent numbers are omitted from the summary and a missing site number can be supplied" do
    @submission.update!(campsite_number: nil, registration_number: nil)
    @version = @submission.reload.review_version
    get new_admin_reimbursement_request_trip_path(@submission, version: @version)
    assert_select ".trip-reservation .receipt-review-details", text: /Not provided|Registration #|Campsite #/, count: 0
    assert_select ".trip-reservation #campsite_site_number[required]"
    assert_no_difference("Trip.count") { submit(site: { site_number: " " }) }
    assert_response :unprocessable_entity
    submit(site: { site_number: " 21 " })
    assert_equal "21", @submission.reload.campsite.site_number
    assert_nil @submission.campsite_number
  end

  test "a paid request keeps the existing payment ledger and history" do
    payment = CampsiteReimbursementPayment.new(@submission, @admin)
    payment.record_manual!(version: @submission.reload.manual_reimbursement_version, sender_id: @admin.id, method: "check", date: Date.current.iso8601, notes: nil, reference: "123")
    attempt = @submission.reload.reimbursement_attempt
    assert_no_difference [ "CampsiteReimbursement.count", "CampsiteReimbursementAttempt.count" ] do
      submit(version: @submission.review_version)
    end
    assert @submission.reload.paid?
    assert_equal attempt, @submission.campsite.reimbursement_attempt
    assert @submission.campsite.registration_reimbursed?
    assert_nil @submission.campsite_reimbursement
  end

  test "only trip managers can create a trip from a request on open and save" do
    assert_no_difference [ "Trip.count", "Campsite.count" ] do
      [ roles(:finance_admin), roles(:technical_admin) ].each do |role|
        @admin.roles = [ role ]
        get new_admin_reimbursement_request_trip_path(@submission, version: @version)
        assert_redirected_to root_path
        submit
        assert_redirected_to root_path
      end
    end
  end

  test "trip and site admins can create trips from confirmed requests without finance" do
    @admin.roles = [ roles(:super_admin) ]
    get new_admin_reimbursement_request_trip_path(@submission, version: @version)
    assert_response :success
    @admin.roles = [ roles(:trip_admin) ]
    assert_difference("Trip.count") { submit }
    assert @submission.reload.campsite
    assert @submission.pending?
  end

  test "matching dates still allow a separate new trip linked exactly once" do
    existing = trips(:jtree)
    existing.update!(start_date: @submission.arrival_date, end_date: @submission.checkout_date)
    assert_no_difference [ "Trip.count", "Campsite.count" ] do
      get new_admin_reimbursement_request_trip_path(@submission, version: @version)
      assert_response :success
    end
    assert_difference [ "Trip.count", "Campsite.count" ], 1 do
      submit
      submit
    end
    assert @submission.reload.pending?
    assert_not_equal existing, @submission.campsite.trip
    assert_equal "Desert weekend", @submission.campsite.trip.name
    assert_nil @submission.campsite.reimbursement_attempt
  end

  test "a confirmed club expense cannot be used as the source of a trip" do
    @submission = users(:sam).reimbursement_requests.create!(request_type: "club_expense",
      expense_date: "2027-11-05", description: "Firewood", fees_paid: "30",
      field_confirmations: ReimbursementRequest::EXPENSE_REVIEW_FIELDS.index_with { @admin.id })
    @version = @submission.reload.review_version
    assert_no_difference [ "Trip.count", "Campsite.count" ] do
      get new_admin_reimbursement_request_trip_path(@submission, version: @version)
      assert_redirected_to admin_campsite_reviews_path
      submit
      assert_redirected_to admin_campsite_reviews_path
    end
  end

  test "a changed, unconfirmed or closed request and a tampered trip cannot create records" do
    assert_no_difference [ "Trip.count", "Campsite.count" ] do
      submit(version: nil)
      assert_redirected_to admin_campsite_reviews_path
      submit(trip: { trip_type: "day_trip" })
      assert_redirected_to admin_campsite_reviews_path
      submit(trip: { status: "archived" })
      assert_redirected_to admin_campsite_reviews_path
      @submission.update!(campsite_number: "009")
      get new_admin_reimbursement_request_trip_path(@submission, version: @version)
      assert_redirected_to admin_campsite_reviews_path
      submit
      assert_redirected_to admin_campsite_reviews_path
      confirmations = @submission.field_confirmations
      @submission.update!(field_confirmations: {})
      submit(version: @submission.reload.review_version)
      assert_redirected_to admin_campsite_reviews_path
      @submission.update!(field_confirmations: confirmations, status: "withdrawn")
      submit(version: @submission.reload.review_version)
      assert_redirected_to admin_campsite_reviews_path
      @submission.update!(status: "denied", denial_reason: "Duplicate reservation")
      submit(version: @submission.reload.review_version)
      assert_redirected_to admin_campsite_reviews_path
    end
  end

  private

  def submit(trip: {}, site: {}, version: @version)
    post admin_reimbursement_request_trip_path(@submission),
      params: { version: version, trip: @trip_fields.merge(trip), campsite: @site_fields.merge(site) }
  end
end

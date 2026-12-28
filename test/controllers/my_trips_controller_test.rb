require "test_helper"

class MyTripsControllerTest < ActionDispatch::IntegrationTest
  test "signed out visitors have no personal trip navigation or access" do
    get trips_path
    assert_select ".my-trips-nav", count: 0
    [ my_trips_path, coordinated_my_trips_path ].each do |path|
      get path
      assert_redirected_to new_session_path
    end
  end

  test "a participant sees only personal history and cannot request someone else's coordinated trips" do
    log_in_as users(:sam)
    get my_trips_path(user_id: users(:alex).id)
    assert_response :success
    assert_select ".my-trips-nav a", count: 1
    assert_select ".my-trips-nav a[aria-current=page][href=?]", my_trips_path, text: "Trips and transactions"
    assert_select "p.muted", "No trip signups yet."
    assert_select "a[href=?]", coordinated_my_trips_path, count: 0
    get coordinated_my_trips_path(user_id: users(:alex).id)
    assert_response :not_found
    refute_includes response.body, trips(:yosemite).name
  end

  test "coordinators see their own trips with the existing public and management links" do
    trips(:jtree).update!(campsite_coordinator: users(:sam))
    log_in_as users(:alex)
    get coordinated_my_trips_path(user_id: users(:sam).id)
    assert_response :success
    assert_select ".my-trips-nav a[aria-current=page]", "Coordinated trips"
    assert_select ".public-nav a[href=?]", coordinated_my_trips_path, count: 1
    assert_select ".public-nav a[href=?]", my_trips_path, count: 1
    assert_select "main a[href=?]", trip_path(trips(:yosemite)), text: "Yosemite Valley Spring"
    assert_select "main a[href=?]", admin_trip_path(trips(:yosemite)), text: "Manage trip"
    refute_includes response.body, trips(:jtree).name
  end

  test "trips and transactions show confirmed and waitlisted signups for signed in user" do
    user = users(:sam)
    user_signup = create_campsite_signup!(campsite: campsites(:yosemite_a), user: user)
    user_signup.payments.create!(
      source: "stripe",
      status: "paid",
      amount_cents: 4000,
      paid_at: Time.utc(2026, 6, 1, 1, 0),
      stripe_payment_intent_id: "pi_profile_sam"
    )
    user_signup.payments.create!(
      source: "stripe",
      status: "pending",
      amount_cents: 9000
    )
    other_user = User.create!(
      first_name: "Other",
      last_name: "Participant",
      email: "other-profile-transactions@example.com",
      password: "password"
    )
    other_signup = create_campsite_signup!(campsite: campsites(:jtree_a), user: other_user)
    other_signup.payments.create!(
      source: "stripe",
      status: "paid",
      amount_cents: 7000,
      paid_at: Time.zone.local(2026, 6, 1, 10, 0)
    )
    day_trip = create_day_trip!(name: "Vent 5 Profile", start_date: Date.new(2026, 9, 12))
    DayTripSignup.create!(
      trip: day_trip,
      user: user,
      status: "waitlisted",
      climbing_abilities: [ "top_rope" ]
    )
    log_in_as(user)

    with_env("STRIPE_ACCOUNT_ID" => "acct_profile_123") do
      get my_trips_path
    end

    assert_response :success
    assert_select "h1", text: "Trips and transactions"
    assert_select "table.user-trip-history-table" do
      trip_rows = css_select("tbody").first.children.select { |child| child.element? && child.name == "tr" }

      assert_equal [
        "Trip",
        "Signup",
        "Dates",
        "Transactions"
      ], css_select("thead").first.css("th").map { |header| header.text.strip }
      assert_equal 2, trip_rows.size
      assert_select "a[href='#{trip_path(trips(:yosemite))}']", text: "Yosemite Valley Spring"
      assert_select "a[href='#{trip_path(day_trip)}']", text: "Vent 5 Profile"
      assert_select ".status", text: "Confirmed"
      assert_select ".status", text: "Waitlisted"
      assert_select "td", text: "$40.00"
      assert_select ".transaction-status", text: "Paid"
      assert_select ".user-trip-transaction-summary .muted", text: "5/31/26"
      assert_select "button", text: "View"
      assert_select "td", text: /No transactions yet/
      assert_select "td", text: "$90.00", count: 0
      assert_select "td", text: "$70.00", count: 0
      assert_select "td", text: "Other Participant", count: 0
    end
    assert_select "dialog.transaction-details-modal", text: /Payment details/
    assert_select "dialog.transaction-details-modal" do
      assert_select "dt", text: "Trip", count: 0
      assert_select "dt", text: "Participant"
      assert_select "dt", text: "Status"
      assert_select "dt", text: "Amount"
      assert_select "dt", text: "Amount Refunded"
      assert_select "dt", text: "Source", count: 0
      assert_select "dt", text: "Remaining refundable", count: 0
      assert_select "dt", text: "Waived reason", count: 0
      assert_select "a[href='https://dashboard.stripe.com/acct_profile_123/test/payments/pi_profile_sam']", count: 0
    end
  end

  private

  def with_env(values)
    originals = values.keys.index_with { |key| ENV[key] }
    values.each do |key, value|
      value.nil? ? ENV.delete(key) : ENV[key] = value
    end

    yield
  ensure
    originals.each do |key, value|
      value.nil? ? ENV.delete(key) : ENV[key] = value
    end
  end

  def create_day_trip!(name:, start_date:)
    Trip.create!(
      trip_type: "day_trip",
      name: name,
      location: "Marin Coast",
      start_date: start_date,
      description: "Single day cragging.",
      status: "published",
      meeting_time: "08:30",
      meeting_location: "Vent 5 Parking Trailhead",
      meeting_location_url: "https://maps.google.com/?q=Vent+5",
      late_arrival_instructions: "If you are running late, hike toward the main wall.",
      participant_capacity: 8,
      climbing_types: [ "sport" ]
    )
  end
end

require "test_helper"

class Analytics::DashboardTest < ActiveSupport::TestCase
  class Reports
    attr_reader :requests

    def reports(requests)
      @requests = requests
      requests.transform_values { {} }
    end
  end

  test "trip reports use only the exact public trip path and complete days" do
    client = Reports.new
    trip = trips(:jtree)
    dashboard = Analytics::Dashboard.new(days: 90, trip: trip, client: client)
    assert_equal 90, dashboard.dates.count
    assert_equal TripCalendar::TIME_ZONE.today - 1, dashboard.dates.last
    assert_equal dashboard.dates.first - 1, dashboard.previous.last
    assert_equal 90, dashboard.daily.size
    assert_equal [ 0, 0 ], dashboard.daily.first
    assert_empty dashboard.breakdown(:devices)
    assert_not client.requests.key?(:trips)
    client.requests.each_value do |request|
      assert_equal "^/trips/#{trip.id}$", request.dig(:dimensionFilter, :filter, :stringFilter, :value)
    end
  end

  test "confirmed and waitlisted records respect period boundaries and trip filters" do
    signup = create_campsite_signup!(campsite: campsites(:yosemite_a), user: users(:sam))
    dashboard = Analytics::Dashboard.new(days: 7, trip: signup.trip, client: Reports.new)
    start = dashboard.dates.first.in_time_zone(TripCalendar::TIME_ZONE)
    signup.update_column(:created_at, start)
    waitlist = create_waitlisted_signup!(trip: signup.trip, user: users(:alex))
    waitlist.update_column(:created_at, start - 1.second)
    assert_equal [ 1, 0 ], dashboard.metrics["Confirmed signups"]
    assert_equal [ 0, 1 ], dashboard.metrics["Waitlisted"]
    other = Analytics::Dashboard.new(days: 7, trip: trips(:jtree), client: Reports.new)
    assert_equal [ 0, 0 ], other.metrics["Confirmed signups"]
  end

  test "canceled signups use the creation period and stay separate from confirmed counts" do
    signup = create_campsite_signup!(campsite: campsites(:yosemite_a), user: users(:sam))
    dashboard = Analytics::Dashboard.new(days: 7, client: Reports.new)
    signup.update!(status: "canceled", created_at: dashboard.dates.first.in_time_zone(TripCalendar::TIME_ZONE))
    assert_equal [ 1, 0 ], dashboard.metrics["Canceled signups"]
    assert_equal [ 0, 0 ], dashboard.metrics["Confirmed signups"]
    other = Analytics::Dashboard.new(days: 7, trip: trips(:jtree), client: Reports.new)
    assert_equal [ 0, 0 ], other.metrics["Canceled signups"]
  end

  test "six months uses calendar arithmetic and compares equal day counts" do
    travel_to TripCalendar::TIME_ZONE.local(2026, 8, 31, 12) do
      dashboard = Analytics::Dashboard.new(days: "6m", client: Reports.new)
      assert_equal Date.new(2026, 2, 28), dashboard.dates.first
      assert_equal Date.new(2026, 8, 30), dashboard.dates.last
      assert_equal dashboard.dates.count, dashboard.previous.count
      assert_equal dashboard.dates.count, dashboard.daily.size
    end
  end

  test "nine months spans the previous year and ends yesterday" do
    travel_to TripCalendar::TIME_ZONE.local(2026, 5, 15, 12) do
      dashboard = Analytics::Dashboard.new(days: "9m", client: Reports.new)
      assert_equal Date.new(2025, 8, 15), dashboard.dates.first
      assert_equal Date.new(2026, 5, 14), dashboard.dates.last
      assert_equal dashboard.dates.count, dashboard.previous.count
    end
  end

  test "site filters admin traffic and only ranks trip detail pages" do
    client = Reports.new
    Analytics::Dashboard.new(days: 30, client: client)
    assert_equal "/admin(/.*)?", client.requests[:current].dig(:dimensionFilter, :notExpression, :filter, :stringFilter, :value)
    assert_equal "^/trips/[0-9]+$", client.requests[:trips].dig(:dimensionFilter, :filter, :stringFilter, :value)
  end
end

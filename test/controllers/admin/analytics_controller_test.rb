require "test_helper"

class Admin::AnalyticsControllerTest < ActionDispatch::IntegrationTest
  setup do
    @original_client = Analytics::Client.method(:new)
    @client = Analytics::Client.new(property: nil)
    client = @client
    Analytics::Client.define_singleton_method(:new) { client }
  end

  teardown do
    Analytics::Client.define_singleton_method(:new, @original_client)
  end

  test "traffic, daily comparisons, device shares and trip links render together" do
    log_in_as(users(:alex))
    trip = trips(:jtree)
    row = lambda do |dimension, *metrics|
      { "dimensionValues" => Array(dimension).map { |value| { "value" => value } },
        "metricValues" => metrics.map { |value| { "value" => value.to_s } } }
    end
    date = TripCalendar::TIME_ZONE.today - 1
    @client.define_singleton_method(:reports) do |_|
      {
        current: { "rows" => [ row.call(nil, 1284, 5831, 846) ] },
        prior: { "rows" => [ row.call(nil, 1000, 4700, 829) ] },
        daily: { "rows" => [ row.call(date.strftime("%Y%m%d"), 52), row.call((date - 7).strftime("%Y%m%d"), 41) ] },
        devices: { "rows" => [ row.call("mobile", 68), row.call("desktop", 28), row.call("tablet", 4) ] },
        browsers: { "rows" => [ row.call("Chrome", 27) ] },
        systems: { "rows" => [ row.call("macOS", 19) ] },
        sources: { "rows" => [ row.call("Organic Search", 31) ] },
        trips: { "rows" => [ row.call("/trips/#{trip.id}", 342, 891) ] }
      }
    end
    get admin_analytics_url(days: 7)
    assert_response :success
    assert_select ".analytics-metrics strong", "1,284"
    assert_select ".analytics-chart output", /52 .*41/
    assert_select ".analytics-share strong", "68%"
    assert_select ".analytics-row a[href=?]", admin_analytics_path(days: 7, trip_id: trip.id), text: trip.name
    assert_select ".analytics-labels span", "Canceled"
    assert_select ".analytics-chart svg polyline", count: 2
  end

  test "super admins can view signups without Google credentials" do
    log_in_as(users(:alex))
    get admin_analytics_url(days: 999)
    assert_response :success
    assert_select ".analytics-metrics span", "Canceled signups"
    assert_select ".analytics-notice", /unavailable/
    assert_select ".analytics nav [aria-current=page]", "30 days"
    assert_select ".analytics-empty-chart", /Visitor data unavailable/
    assert_select ".analytics-chart input", count: 0
    assert_select "h3", "Traffic sources"
    assert_select ".analytics-devices h4", count: 3
    assert_select ".analytics-share strong", text: "—", count: 16
    assert_select ".analytics-bars meter", count: 0
  end

  test "signup table works without traffic and keeps the selected period" do
    log_in_as(users(:alex))
    signup = create_campsite_signup!(campsite: campsites(:yosemite_a), user: users(:sam))
    signup.update!(status: "canceled", created_at: 45.days.ago)
    get admin_analytics_url(days: 90)
    assert_select "h3", "Signups by trip"
    assert_select ".analytics-row a[href=?]", admin_analytics_path(days: 90, trip_id: signup.trip_id)
    assert_select ".analytics-row span", /Canceled\s*1/
    assert_select ".analytics-row span", text: /—/, count: 2
    { "6m" => "6 months", "9m" => "9 months" }.each do |period, label|
      get admin_analytics_url(days: period)
      assert_select ".analytics nav [aria-current=page]", label
      assert_select ".analytics-row a[href=?]", admin_analytics_path(days: period, trip_id: signup.trip_id)
      get admin_analytics_url(days: period, trip_id: signup.trip_id)
      assert_select ".analytics nav [aria-current=page]", label
      assert_select "main a[href=?]", admin_analytics_path(days: period), text: "All trip analytics"
    end
    get admin_analytics_url(days: 7)
    assert_select ".analytics-row", count: 0
    assert_select "p", "No signups recorded for these dates."
  end

  test "trip admins can inspect one trip" do
    assign_role(users(:sam), :trip_admin)
    log_in_as(users(:sam))
    get admin_analytics_url(trip_id: trips(:jtree).id, days: 7)
    assert_response :success
    assert_select "h2", "Trip interest"
    assert_select ".analytics-empty-chart", count: 1
    assert_select ".analytics-devices h4", count: 3
    assert_select ".analytics nav [aria-current=page]", "7 days"
    assert_select ".analytics-heading a", trips(:jtree).name
  end

  test "coordinators cannot inspect site traffic" do
    trips(:jtree).update!(campsite_coordinator: users(:sam))
    log_in_as(users(:sam))
    get admin_analytics_url
    assert_redirected_to root_url
  end
end

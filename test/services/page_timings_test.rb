require "test_helper"

class PageTimingsTest < ActiveSupport::TestCase
  test "pairs slow requests with their own query data and limits the ranking" do
    metrics = PageTimings.new
    metrics.rotate(1, 0, process_swap_bytes: 80)
    15.times { |i| metrics.record(i, i, page: "Action#{i}") }
    metrics.record(60, 55, page: "Trips#show", queries: 23)
    metrics.record(110, 12, page: "Trips#show", queries: 3)
    interval = metrics.rotate(1, 1, process_swap_bytes: 30).fetch(:interval)
    assert_equal(-50, interval[:process_swap_bytes])
    assert_equal 10, interval[:pages].size
    assert_equal({ page: "Trips#show", count: 2, ms: 110, db_ms: 12, queries: 3 }, interval[:pages].first)
  end

  test "intervals aggregate requests and ignore gaps and counter resets" do
    metrics = PageTimings.new
    assert_empty metrics.rotate(1, 0, swap_bytes: 50, pswpin: 12, pswpout: 20)
    20.times { |i| metrics.record(i + 1, i * 2) }
    interval = metrics.rotate(1, 1, swap_bytes: 40, pswpin: 15, pswpout: 2).fetch(:interval)
    assert_equal({ median: 10.5, p95: 19 }, interval[:response])
    assert_equal({ median: 19, p95: 36 }, interval[:database])
    assert_equal [ -10, 3, nil ], interval.values_at(:swap_bytes, :pswpin, :pswpout)
    assert_equal 0, metrics.rotate(1, 2, {}).dig(:interval, :requests)
    assert_empty metrics.rotate(1, 4, {})
    assert_empty metrics.rotate(2, 5, {})
    metrics.stop
    assert_empty metrics.rotate(2, 6, {})
  end
end

class PageTimingRequestsTest < ActionDispatch::IntegrationTest
  test "records real Rails HTML timings without dashboard traffic or request details" do
    PAGE_TIMINGS.rotate(123, 0, {})
    get root_path
    get admin_memory_path
    get admin_memory_sample_path, as: :json
    interval = PAGE_TIMINGS.rotate(123, 1, {}).fetch(:interval)
    assert_equal 1, interval[:requests]
    assert_operator interval.dig(:response, :median), :>, 0
    assert_operator interval.dig(:database, :median), :>=, 0
    page = interval.fetch(:pages).sole
    assert_equal "home#index", page[:page]
    assert_equal %i[count db_ms ms page queries], page.keys.sort
    assert_equal %i[capped database pages requests response], interval.keys.sort
  ensure
    PAGE_TIMINGS.stop
  end
end

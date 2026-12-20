require "test_helper"

class Analytics::ClientTest < ActiveSupport::TestCase
  setup do
    @client = Analytics::Client.new(property: "123")
    @client.define_singleton_method(:credentials) do
      Object.new.tap do |credentials|
        credentials.define_singleton_method(:fetch_access_token!) { |connection:| { "access_token" => "test" } }
      end
    end
    @original_cache = Rails.cache
    Rails.cache = ActiveSupport::Cache.lookup_store(:solid_cache_store)
    @original_start = Net::HTTP.method(:start)
    http = @http = Object.new
    Net::HTTP.define_singleton_method(:start) { |*args, &block| block.call(http) }
  end

  teardown do
    Net::HTTP.define_singleton_method(:start, @original_start)
    Rails.cache = @original_cache
  end

  test "splits reports into batches of five and caches successful responses for one hour" do
    sizes = []
    @http.define_singleton_method(:post) do |path, body, headers|
      batch = JSON.parse(body).fetch("requests")
      sizes << batch.size
      Net::HTTPOK.new("1.1", "200", "OK").tap do |response|
        response.define_singleton_method(:body) { { reports: batch }.to_json }
      end
    end
    requests = 8.times.to_h { |i| [ i, { "name" => i } ] }
    2.times { assert_equal requests, @client.reports(requests) }
    assert_equal [ 5, 3 ], sizes
    travel 61.minutes do
      assert_equal requests, @client.reports(requests)
      assert_equal [ 5, 3, 5, 3 ], sizes
    end
  end

  test "missing property permissions do not cache a failed request" do
    attempts = 0
    @http.define_singleton_method(:post) do |*args|
      attempts += 1
      Net::HTTPForbidden.new("1.1", "403", "Forbidden")
    end
    2.times { assert_nil @client.reports(current: {}) }
    assert_equal 2, attempts
  end
end

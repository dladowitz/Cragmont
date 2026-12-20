require "test_helper"

class BucketeerStorageTest < ActiveSupport::TestCase
  setup do
    @client = Aws::S3::Client.new(region: "us-east-1", stub_responses: true)
    @storage = BucketeerStorage.new(@client, "test-bucket")
  end

  test "counts every page without prefix, file downloads or identifying output" do
    @client.stub_responses(:list_objects_v2,
      { contents: [ { key: "one/a", size: 1_000_000_000 }, { key: "two/b", size: 250_000_000 } ],
        is_truncated: true, next_continuation_token: "next" },
      { contents: [ { key: "other", size: 1_250_000_000 } ], is_truncated: false })
    freeze_time do
      assert_equal({ used: 2_500_000_000, remaining: 2_500_000_000, percent: 50.0, measured_at: Time.current.iso8601 }, @storage.measure)
    end
    assert_equal [ :list_objects_v2 ] * 2, @client.api_requests.pluck(:operation_name)
    assert_equal [ { bucket: "test-bucket" }, { bucket: "test-bucket", continuation_token: "next" } ], @client.api_requests.pluck(:params)
  end

  test "empty bucket and overage are valid measurements" do
    @client.stub_responses(:list_objects_v2, { contents: [], is_truncated: false },
      { contents: [ { size: 6_000_000_000 } ], is_truncated: false })
    assert_equal 0, @storage.measure[:used]
    assert_equal [ 120.0, -1_000_000_000 ], @storage.measure.values_at(:percent, :remaining)
  end

  test "failed or incomplete listings never produce a partial total" do
    @client.stub_responses(:list_objects_v2, { contents: [ { size: 200 } ], is_truncated: true, next_continuation_token: "next" }, "AccessDenied")
    assert_nil @storage.measure
    @client.stub_responses(:list_objects_v2, is_truncated: true)
    assert_nil @storage.measure
  end
end

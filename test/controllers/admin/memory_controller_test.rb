require "test_helper"

class Admin::MemoryControllerTest < ActionDispatch::IntegrationTest
  test "super admins have private uncached access to aggregate measurements only" do
    users(:alex).roles = [ roles(:platform_admin) ]
    log_in_as users(:alex)
    get admin_memory_path
    assert_response :success
    assert_select ".admin-nav details", text: /Backend/ do
      assert_select "a[aria-current=page][href=?]", admin_memory_path, text: "Memory / Storage"
    end
    assert_select "[data-memory-url-value=?]", admin_memory_sample_path
    get admin_memory_sample_path
    assert_response :success
    assert_includes response.headers["Cache-Control"], "no-store"
    assert_equal({ "active" => false, "readings" => [] }, response.parsed_body)
    assert_empty MemorySample.all
    post admin_memory_recordings_path, params: { hours: "ongoing" }
    assert_difference "MemorySample.count", 0 do
      get admin_memory_sample_path
      get admin_memory_sample_path
    end
    assert response.parsed_body.fetch("active")
    data = response.parsed_body.fetch("readings").sole.last
    assert_empty data.keys - %w[method groups skipped incomplete_tree roles_unavailable process_ram_kib threaded_queue]
    assert_empty data.fetch("groups").keys - ProcessMemory::GROUPS.keys.map(&:to_s)
    data.fetch("groups").each_value do |entry|
      assert_equal %w[count kib], entry.keys.sort
      assert_operator entry.fetch("kib"), :>=, 0
    end
    assert_operator data.dig("groups", "web", "kib"), :>, 0
  end

  test "sign-in and super admin access are required for both requests" do
    get admin_memory_path
    assert_redirected_to new_session_path
    get admin_memory_sample_path
    assert_response :unauthorized
    get admin_memory_upload_storage_path
    assert_response :unauthorized
    log_in_as users(:sam)
    [ nil, :finance_admin, :trip_admin ].each do |role|
      assign_role(users(:sam), role) if role
      get admin_memory_path
      assert_redirected_to root_path
      get admin_memory_sample_path
      assert_response :forbidden
      get admin_memory_upload_storage_path
      assert_response :forbidden
      patch admin_disable_memory_path, params: { recording_id: 1 }, as: :json
      assert_response :forbidden
      if role
        get admin_finances_path
        assert_select ".admin-nav a[href=?]", admin_memory_path, count: 0
      end
    end
  end

  test "development previews the plan without a storage connection and rejects direct requests" do
    log_in_as users(:alex)
    assert_not BucketeerStorage.hosted?("development")
    assert_nil BucketeerStorage.measure
    get admin_memory_path
    assert_select "#upload-storage[data-controller], #upload-storage[data-upload-storage-url-value]", count: 0
    assert_select "#upload-storage button[disabled]", text: "Refresh usage"
    assert_select "#upload-storage .memory-stats strong", text: "—", count: 3
    assert_select "#upload-storage .memory-stats strong", text: "5 GB"
    get admin_memory_upload_storage_path
    assert_response :not_found
  end

  test "staging and production serve shared totals to backend readers" do
    original = BucketeerStorage.method(:measure)
    hosted = BucketeerStorage.method(:hosted?)
    BucketeerStorage.define_singleton_method(:measure) { { used: 100 } }
    log_in_as users(:alex)
    %w[staging production].each do |environment|
      BucketeerStorage.define_singleton_method(:hosted?) { hosted.call(environment) }
      [ :super_admin, :technical_admin, :platform_admin ].each do |role|
        users(:alex).roles = [ roles(role) ]
        get admin_memory_path
        assert_select "#upload-storage .sensitive-caution p", text: "Staging and production share one Bucketeer bucket. The usage shown here is the combined total for both environments."
        assert_select "#upload-storage strong", text: "5 GB"
        get admin_memory_upload_storage_path
        assert_response :success
        assert_includes response.headers["Cache-Control"], "no-store"
        assert_equal({ "used" => 100 }, response.parsed_body)
      end
    end
  ensure
    BucketeerStorage.define_singleton_method(:hosted?, hosted)
    BucketeerStorage.define_singleton_method(:measure, original)
  end
end

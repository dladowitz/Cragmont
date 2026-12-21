require "test_helper"

class Admin::MemoryRecordingsControllerTest < ActionDispatch::IntegrationTest
  test "recordings and plan settings require a super admin" do
    recording = MemoryRecording.start!(1)
    get admin_memory_recording_path(recording, format: :json)
    assert_response :unauthorized
    assign_role(users(:sam), :finance_admin)
    assign_role(users(:sam), :trip_admin)
    log_in_as users(:sam)
    get admin_memory_recording_path(recording)
    assert_redirected_to root_path
    get admin_memory_recording_path(recording, format: :json)
    assert_response :forbidden
    post admin_memory_recordings_path, params: { hours: "4" }, as: :json
    assert_response :forbidden
    delete admin_memory_recording_path(recording), as: :json
    assert_response :forbidden
    patch admin_memory_limit_path, params: { amount: "1", unit: "GB" }, as: :json
    assert_response :forbidden
    delete admin_memory_limit_path, as: :json
    assert_response :forbidden
    assert_nil SiteSetting.current.database_limit_bytes
    assert_equal recording, MemoryRecording.sole
  end

  test "approved durations, protected aggregate history and targeted deletion" do
    users(:alex).roles = [ roles(:platform_admin) ]
    log_in_as users(:alex)
    post admin_memory_recordings_path, params: { hours: "3" }
    assert_response :unprocessable_entity
    post admin_memory_recordings_path, params: { hours: "12" }
    recording = MemoryRecording.sole
    assert_equal 12, recording.hours
    assert_equal 1, recording.memory_samples.count
    assert_no_difference "MemoryRecording.count" do
      post admin_memory_recordings_path, params: { hours: "1" }
    end
    get admin_memory_recording_path(recording, format: :json)
    assert_response :success
    assert_includes response.headers["Cache-Control"], "no-store"
    assert_equal %w[ends readings started], response.parsed_body.keys.sort
    assert_equal recording.memory_samples.sole.reading, response.parsed_body["readings"].sole.last
    other = MemoryRecording.create!(started_at: 2.hours.ago, ends_at: 1.hour.ago)
    delete admin_memory_recording_path(recording)
    assert_equal other, MemoryRecording.sole
    assert_empty MemorySample.all
  end

  test "timed sessions include only their own row and samples in a single grouped storage query" do
    log_in_as users(:alex)
    saved = MemoryRecording.create!(started_at: 3.hours.ago, ends_at: 2.hours.ago)
    stopped = MemoryRecording.create!(started_at: 2.hours.ago, ends_at: 2.hours.from_now, stopped_at: 1.hour.ago)
    active = MemoryRecording.start!(1)
    [ active, saved ].each_with_index do |recording, index|
      (index + 1).times do |slot|
        recording.memory_samples.create!(slot: slot, captured_at: recording.started_at + slot * 30, reading: { web: 1000 })
      end
    end
    sizes = MemoryRecording.timed.with_storage_bytes.index_by(&:id)
    [ saved, stopped, active ].each do |session|
      metadata = MemoryRecording.where(id: session.id).pick(Arel.sql("pg_column_size(memory_recordings.*)"))
      samples = session.memory_samples.pluck(Arel.sql("pg_column_size(memory_samples.*)")).sum
      assert_equal metadata + samples, sizes.fetch(session.id).storage_bytes
    end
    assert_queries_match(/pg_column_size/, count: 1) { get admin_memory_path }
    assert_select "#recordings .recording-storage", count: 3
    sizes.each_value do |session|
      assert_select "#memory_recording_#{session.id} .recording-storage strong", "#{session.storage_bytes} bytes"
    end
    active.memory_samples.create!(slot: 1, captured_at: Time.current, reading: { web: 1200 })
    refreshed = MemoryRecording.timed.with_storage_bytes.index_by(&:id)
    assert_operator refreshed.fetch(active.id).storage_bytes, :>, sizes.fetch(active.id).storage_bytes
    assert_equal sizes.fetch(saved.id).storage_bytes, refreshed.fetch(saved.id).storage_bytes
    assert_no_queries_match(/pg_column_size|pg_database_size/) { get admin_memory_sample_path }
  end

  test "storage sizing happens outside live sampling and limits persist until cleared" do
    users(:alex).roles = [ roles(:platform_admin) ]
    log_in_as users(:alex)
    get admin_memory_path
    assert_select "#storage", text: /Essential-0/
    assert_select "#storage", text: /does not measure production usage/
    assert_select "#storage strong", text: "1 GB"
    assert_select "#largest-tables p", text: /These tables use .*% of the database/
    assert_select "#largest-tables tbody tr", count: 10 do
      assert_select "th[scope=row]", count: 10
      assert_select "td[data-label='Share of DB']", text: /%/, count: 10
    end
    patch admin_memory_limit_path, params: { amount: "10", unit: "GB" }
    assert_equal 10_000_000_000, SiteSetting.current.database_limit_bytes
    follow_redirect!
    assert_select "#storage", text: /10 GB/
    patch admin_memory_limit_path, params: { amount: "-2", unit: "GiB" }
    assert_equal 10_000_000_000, SiteSetting.current.database_limit_bytes
    assert_no_queries_match(/pg_database_size|pg_stat_user_tables/) { get admin_memory_sample_path }
    delete admin_memory_limit_path
    assert_nil SiteSetting.current.database_limit_bytes
  end
end

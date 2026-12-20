require "test_helper"

class Admin::PlatformAccessTest < ActionDispatch::IntegrationTest
  setup do
    @actor = users(:sam)
    @other = users(:alex)
    assign_role(@actor, :super_admin)
    log_in_as @actor
  end

  test "site admin alone keeps ordinary trip and club access without restricted financial data" do
    get admin_trips_path
    assert_response :success
    assert_select ".admin-nav summary", text: "Finances", count: 0
    get admin_users_path
    assert_response :success
    get admin_user_path(@other)
    assert_select "h2", text: /Payment Provider|Reimbursement Account/, count: 0
    get admin_trip_path(trips(:yosemite))
    assert_response :success
    assert_select ".trip-reimbursement-summary, .campsite-fee-summary, .campsite-registration-reimbursement-modal", count: 0
    get post_trip_admin_trip_path(trips(:yosemite))
    assert_select "#readiness-post_trip", text: /All campsites reimbursed/, count: 0
    [ admin_finances_path, admin_payment_settings_path, admin_individual_payment_settings_path,
      admin_campsite_reimbursements_path, admin_reimbursement_requests_path,
      edit_admin_user_payout_destination_path(@other) ].each do |path|
      get path
      assert_redirected_to root_path
    end
    [ admin_payment_provider_path, admin_user_payment_provider_path(@other), admin_processing_fees_path,
      admin_user_payout_destination_path(@other),
      record_registration_reimbursement_admin_trip_campsite_path(trips(:yosemite), campsites(:yosemite_a)),
      readiness_task_admin_trip_path(trips(:yosemite), "all_campsites_reimbursed") ].each do |path|
      patch path, as: :json
      assert_response :forbidden
    end
    get reimbursements_path
    assert_response :success
  end

  test "site admin sees jobs and monitoring but cannot mutate schedules recordings or limits" do
    recording = MemoryRecording.start!(1)
    get admin_jobs_path
    assert_select ".job-schedule", count: 6
    assert_select ".job-schedule form", count: 0
    get admin_memory_path
    assert_select ".memory form", count: 0
    get admin_memory_sample_path
    assert_response :success
    get admin_memory_recording_path(recording)
    assert_select ".memory form", count: 0
    get admin_memory_recording_path(recording, format: :json)
    assert_response :success
    post run_now_admin_job_path("check_database_storage"), as: :json
    assert_response :forbidden
    patch admin_job_path("check_database_storage"), as: :json
    assert_response :forbidden
    post admin_memory_recordings_path, params: { hours: "ongoing" }, as: :json
    assert_response :forbidden
    patch admin_disable_memory_path, params: { recording_id: recording.id }, as: :json
    assert_response :forbidden
    delete admin_memory_recording_path(recording), as: :json
    assert_response :forbidden
    patch admin_memory_limit_path, as: :json
    assert_response :forbidden
    delete admin_memory_limit_path, as: :json
    assert_response :forbidden
    assert_equal recording, MemoryRecording.active.sole
  end

  test "site admin cannot take over or delete a protected account even with technical and finance grants" do
    assign_role(@actor, :technical_admin)
    assign_role(@actor, :finance_admin)
    Role::SENSITIVE_SLUGS.each do |slug|
      @other.roles = [ roles(slug) ]
      get edit_admin_user_path(@other)
      assert_redirected_to root_path
      patch admin_user_path(@other), params: { user: { email: "other@example.test", role_ids: [ "" ] } }, as: :json
      assert_response :forbidden
      delete admin_user_path(@other), as: :json
      assert_response :forbidden
      assert_equal [ slug ], @other.reload.role_slugs
    end
    get admin_payment_settings_path
    assert_select "form[action=?]", admin_payment_provider_path, count: 0
    assert_select "form[action=?]", admin_processing_fees_path, count: 0
    get admin_reimbursement_requests_path
    assert_response :success
    get admin_jobs_path
    assert_select ".job-schedule form"
    get admin_memory_path
    assert_select ".memory form"
  end

  test "new Super Admin alone has all management powers without changing prior role assignments" do
    @actor.roles = [ roles(:platform_admin) ]
    assert_not @actor.super_admin?
    assert @actor.platform_admin?
    assert_includes TripPolicy::Scope.new(@actor, Trip).resolve, trips(:yosemite)
    assert TripPolicy.new(@actor, trips(:yosemite)).reimburse_campsites?
    assert_not TripPolicy.new(@actor, Trip.new(trip_type: "day_trip")).reimburse_campsites?
    assert ProcessMemoryPolicy.new(@actor, ProcessMemory).manage?
    assert JobSchedulePolicy.new(@actor, JobSchedule).run_now?
    get admin_user_path(@other)
    assert_select "form[action=?]", admin_user_payment_provider_path(@other)
    assert_select "a[href=?]", edit_admin_user_payout_destination_path(@other)
    get admin_payment_settings_path
    assert_select "form[action=?]", admin_processing_fees_path
    assert_select "form[action=?]", admin_payment_provider_path
    get admin_sensitive_admins_path
    assert_select ".sensitive-admin-grant", count: 3
    assert_difference "UserRole.count", 1 do
      2.times { post admin_super_admins_path, params: { user_id: @other.id } }
    end
    assert @other.reload.platform_admin?
    assert @other.super_admin?
    patch admin_user_path(@other), params: { user: { role_ids: [ roles(:super_admin).id ] } }
    assert @other.reload.platform_admin?
  end
end

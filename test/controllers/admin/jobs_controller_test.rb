require "test_helper"
require_relative "../../support/paypal_payout_test_helper"

class Admin::JobsControllerTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper
  include PaypalPayoutTestHelper

  test "signed-out visitors and regular members cannot view or change schedules" do
    post run_now_admin_job_path("refresh_album_covers")
    assert_redirected_to new_session_path
    get admin_jobs_path
    assert_redirected_to new_session_path
    patch admin_job_path("sync_club_calendar"), params: changes
    assert_redirected_to new_session_path
    log_in_as(users(:sam))
    assert_denied
  end

  test "finance admins get Support but no empty Backend menu or Jobs access" do
    assign_role(users(:sam), :finance_admin)
    log_in_as(users(:sam))
    get admin_payment_settings_path
    assert_select ".admin-nav summary", text: "Backend", count: 0
    assert_select ".admin-nav details a[href=?]", admin_users_path, text: "Users"
    assert_select ".admin-nav a[href=?]", admin_trip_reports_path, count: 0
    assert_select ".admin-nav a[href=?]", admin_jobs_path, count: 0
    assert_select ".admin-nav details", text: /Support/ do
      assert_select "a[href=?]", admin_help_requests_path
      assert_select "a[href=?]", admin_how_tos_path
    end
    assert_denied
  end

  test "trip admins retain Analytics but cannot access Jobs" do
    assign_role(users(:sam), :trip_admin)
    log_in_as(users(:sam))
    get admin_trips_path
    assert_select ".admin-nav a[href=?]", admin_users_path, count: 0
    assert_select ".admin-nav details", text: /Backend/ do
      assert_select "a[href=?]", admin_analytics_path
      assert_select "a[href=?]", admin_jobs_path, count: 0
    end
    assert_denied
  end

  test "super admins save a single job and the dynamic schedule changes" do
    users(:alex).roles = [ roles(:platform_admin) ]
    log_in_as(users(:alex))
    get admin_jobs_path
    assert_response :success
    assert_select ".job-schedule", count: 6
    assert_select ".admin-nav details", text: /Backend/ do
      assert_select "a[href=?]", admin_jobs_path
      assert_select "a[href=?]", admin_analytics_path
    end
    key = "sync_club_calendar"
    patch admin_job_path(key), params: changes
    assert_redirected_to admin_jobs_path(anchor: key)
    assert_not JobSchedule.for(key).enabled?
    assert_equal "10m", JobSchedule.for(key).interval
    assert_not SolidQueue::RecurringTask.exists?(key: key)
    patch admin_job_path(key), params: { job_schedule: { enabled: "1", interval: "10m" } }
    assert_equal "*/10 * * * *", SolidQueue::RecurringTask.dynamic.find_by!(key: key).schedule
    patch admin_job_path(key), params: changes
    assert_not SolidQueue::RecurringTask.exists?(key: key)
  end

  test "unknown jobs and arbitrary schedules cannot be submitted" do
    users(:alex).roles = [ roles(:platform_admin) ]
    log_in_as(users(:alex))
    patch admin_job_path("PaypalPayoutJob"), params: changes
    assert_response :not_found
    patch admin_job_path("sync_club_calendar"), params: { job_schedule: { enabled: "1", interval: "* * * * *" } }
    assert_response :unprocessable_entity
    assert_empty JobSchedule.all
  end

  test "Finance notes reflect the configured interval and paused state" do
    assign_role(users(:alex), :technical_admin)
    users(:alex).roles = [ roles(:platform_admin) ]
    log_in_as(users(:alex))
    schedule = JobSchedule.for(JobSchedule::CHECKOUT)
    schedule.update!(interval: "30m")
    get admin_payment_settings_path
    assert_select ".provider-options p", text: /every 30 minutes/
    schedule.update!(enabled: false)
    get admin_user_path(users(:sam))
    assert_select ".provider-options p", text: /reconciliation job is paused/
  end

  test "manual requests queue approved jobs without changing paused settings" do
    users(:alex).roles = [ roles(:platform_admin) ]
    log_in_as users(:alex)
    SiteSetting.current.update!(payment_provider: "paypal")
    with_paypal_env(PAYPAL_CHECKOUT_ENABLED: "true", PAYPAL_PAYOUTS_ENABLED: "true") do
      get admin_jobs_path
      assert_select ".job-schedule form[method=post] button", text: "Run now", count: 6
      assert_select "#reconcile_paypal_checkout code", text: "PAYPAL_CHECKOUT_ENABLED=true"
      assert_select "#reconcile_paypal_payouts code", text: "PAYPAL_PAYOUTS_ENABLED=true"
      assert_select "#reconcile_paypal_checkout p", text: /Automatic schedule enabled every 2½ minutes. PayPal is the club default/
      assert_select "#reconcile_paypal_payouts p", text: /Automatic schedule enabled every 15 minutes/
      JobSchedule::JOBS.except("sync_club_calendar").each do |key, definition|
        schedule = JobSchedule.for(key)
        schedule.update!(enabled: false, interval: "30m")
        assert_enqueued_with(job: definition.fetch(:class).constantize) do
          post run_now_admin_job_path(key), params: changes
        end
        assert_redirected_to admin_jobs_path(anchor: key)
        assert_includes flash[:notice], "queued for a one-time run"
        assert_not schedule.reload.enabled?
        assert_equal "30m", schedule.interval
      end
      get admin_jobs_path
      assert_select "#reconcile_paypal_checkout .warning-status", text: /Paused in Jobs/
      assert_select "#reconcile_paypal_payouts .warning-status", text: /Paused in Jobs/
      assert_select "#reconcile_paypal_payouts button:not([disabled])", text: "Run now"
      assert_empty SolidQueue::RecurringTask.dynamic
    end
  end

  test "Jobs shows only allowlisted Boolean states and never echoes invalid inputs" do
    users(:alex).roles = [ roles(:platform_admin) ]
    log_in_as users(:alex)
    [
      [ "true", "false", "true", "false" ],
      [ "false", "true", "false", "true" ],
      [ nil, "unexpected-payout-value", "unset", "invalid" ],
      [ "unexpected-checkout-value", nil, "invalid", "unset" ],
      [ "TRUE", "", "invalid", "invalid" ]
    ].each do |checkout, payouts, checkout_label, payouts_label|
      with_paypal_env(PAYPAL_CHECKOUT_ENABLED: checkout, PAYPAL_PAYOUTS_ENABLED: payouts) do
        get admin_jobs_path
        assert_response :success
        assert_select ".job-schedule code", count: 2
        assert_select "#reconcile_paypal_checkout code", text: "PAYPAL_CHECKOUT_ENABLED=#{checkout_label}"
        assert_select "#reconcile_paypal_payouts code", text: "PAYPAL_PAYOUTS_ENABLED=#{payouts_label}"
        assert_no_match(/unexpected-(checkout|payout)-value|test-secret|test-webhook/, response.body)
      end
    end
  end

  test "checkout selections and provider gates control manual requests and displayed automatic status" do
    users(:alex).roles = [ roles(:platform_admin) ]
    log_in_as users(:alex)
    with_paypal_env(PAYPAL_CHECKOUT_ENABLED: "true") do
      get admin_jobs_path
      assert_select "#reconcile_paypal_checkout .warning-status", text: /neither the club default nor selected/
      assert_no_enqueued_jobs { post run_now_admin_job_path(JobSchedule::CHECKOUT) }
      users(:sam).update!(payment_provider: "paypal")
      get admin_jobs_path
      assert_select "#reconcile_paypal_checkout p", text: /enabled every 2½ minutes. PayPal is selected for individual users/
      assert_enqueued_with(job: PaypalCheckoutReconciliationJob) { post run_now_admin_job_path(JobSchedule::CHECKOUT) }
    end
    with_paypal_env(PAYPAL_CHECKOUT_ENABLED: "false", PAYPAL_PAYOUTS_ENABLED: "false") do
      get admin_jobs_path
      assert_select "#reconcile_paypal_checkout .warning-status", text: /checkout is disabled in this environment/
      assert_select "#reconcile_paypal_payouts .warning-status", text: /payouts are disabled in this environment/
      [ JobSchedule::CHECKOUT, JobSchedule::PAYOUTS, "sync_club_calendar" ].each do |key|
        assert_select "##{key} button[disabled]", text: "Run now"
      end
      [ JobSchedule::CHECKOUT, JobSchedule::PAYOUTS, "sync_club_calendar" ].each do |key|
        assert_no_enqueued_jobs { post run_now_admin_job_path(key) }
        assert flash[:alert].present?
      end
    end
    assert_no_enqueued_jobs { post run_now_admin_job_path("PaypalPayoutJob") }
    assert_response :not_found
  end

  test "calendar run is gated and consecutive clicks are suppressed for 30 seconds" do
    users(:alex).roles = [ roles(:platform_admin) ]
    log_in_as users(:alex)
    original = ClubCalendarSync.method(:configured?)
    ClubCalendarSync.define_singleton_method(:configured?) { true }
    assert_enqueued_with(job: ClubCalendarSyncJob) { post run_now_admin_job_path("sync_club_calendar") }
    runner = ManualJobRun.new(JobSchedule.for("refresh_album_covers"), cache: ActiveSupport::Cache::MemoryStore.new)
    assert_enqueued_with(job: AlbumCoverRefreshJob) { assert_nil runner.enqueue }
    assert_no_enqueued_jobs { assert_match(/30 seconds/, runner.enqueue) }
    travel 31.seconds do
      assert_enqueued_with(job: AlbumCoverRefreshJob) { assert_nil runner.enqueue }
    end
  ensure
    ClubCalendarSync.define_singleton_method(:configured?, original) if original
  end

  private

  def changes
    { job_schedule: { enabled: "0", interval: "10m" } }
  end

  def assert_denied
    assert_no_enqueued_jobs { post run_now_admin_job_path("refresh_album_covers"), as: :json }
    assert_response :forbidden
    get admin_jobs_path, as: :json
    assert_response :forbidden
    patch admin_job_path("sync_club_calendar"), params: changes, as: :json
    assert_response :forbidden
    assert_empty JobSchedule.all
  end
end

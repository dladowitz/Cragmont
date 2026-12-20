require "test_helper"
require_relative "../support/paypal_payout_test_helper"

class RecurringJobSchedulerTest < ActiveSupport::TestCase
  include PaypalPayoutTestHelper

  test "production and staging run the dynamic scheduler without static duplicates" do
    queue = ActiveSupport::ConfigurationFile.parse(Rails.root.join("config/queue.yml"))
    static = ActiveSupport::ConfigurationFile.parse(Rails.root.join("config/recurring.yml"))
    %w[production staging].each do |env|
      assert_equal true, queue.dig(env, "scheduler", "dynamic_tasks_enabled")
      assert_equal 5, queue.dig(env, "scheduler", "polling_interval")
      assert_empty static.fetch(env)
    end
  end

  test "startup replaces legacy tasks once and preserves the six defaults" do
    with_paypal_env(PAYPAL_CHECKOUT_ENABLED: "true") do
      SolidQueue::RecurringTask.from_configuration(JobSchedule::CHECKOUT,
        class: "PaypalCheckoutReconciliationJob", schedule: "every minute").save!
      RecurringJobScheduler.sync_all
      tasks = SolidQueue::RecurringTask.dynamic.index_by(&:key)
      assert_equal 7, tasks.size
      assert_empty SolidQueue::RecurringTask.static
      start = Time.utc(2026, 12, 1, 23, 58)
      midnight = start + 2.minutes
      assert_equal midnight, tasks.fetch("check_database_storage").next_time_after(start)
      assert_equal midnight + 1.hour, tasks.fetch("check_database_storage").next_time_after(midnight)
      assert_equal midnight + 12.minutes, tasks.fetch("clear_solid_queue_finished_jobs").next_time_after(start)
      assert_equal midnight + 4.hours, tasks.fetch("refresh_album_covers").next_time_after(start)
      assert_equal midnight, tasks.fetch("sync_club_calendar").next_time_after(start)
      assert_equal midnight, tasks.fetch("reconcile_paypal_payouts").next_time_after(start)
      RecurringJobScheduler.sync_all
      assert_equal tasks.values.map(&:id).sort, SolidQueue::RecurringTask.order(:id).ids
    end
  end

  test "payout flag removes both timers without changing the saved interval or checkout" do
    key = JobSchedule::PAYOUTS
    with_paypal_env(PAYPAL_CHECKOUT_ENABLED: "true", PAYPAL_PAYOUTS_ENABLED: "true") do
      RecurringJobScheduler.sync(key, interval: "150s")
      assert_equal 2, SolidQueue::RecurringTask.dynamic.count
      [ "false", nil ].each do |flag|
        with_paypal_env(PAYPAL_CHECKOUT_ENABLED: "true", PAYPAL_PAYOUTS_ENABLED: flag) do
          RecurringJobScheduler.sync_all
          assert_equal 0, SolidQueue::RecurringTask.where(class_name: "PaypalPayoutReconciliationJob").count
          assert_equal 2, SolidQueue::RecurringTask.where(class_name: "PaypalCheckoutReconciliationJob").count
          assert JobSchedule.for(key).enabled?
          assert_equal "150s", JobSchedule.for(key).interval
          assert_not PaypalPayoutReconciliationJob.perform_later
        end
        RecurringJobScheduler.sync(key)
        assert_equal 2, SolidQueue::RecurringTask.where(class_name: "PaypalPayoutReconciliationJob").count
      end
      RecurringJobScheduler.sync(key, enabled: false)
      assert_not PaypalPayoutReconciliationJob.perform_later
      assert_not SolidQueue::RecurringTask.exists?(class_name: "PaypalPayoutReconciliationJob")
    end
  end

  test "all offered intervals stay evenly spaced through midnight" do
    schedule = JobSchedule.for("sync_club_calendar")
    JobSchedule::INTERVALS.each_key do |interval|
      schedule.interval = interval
      seconds = interval.to_i * { "s" => 1, "m" => 60, "h" => 3600 }.fetch(interval.last)
      times = schedule.task_options.flat_map do |key, options|
        task = SolidQueue::RecurringTask.from_configuration(key, **options)
        assert task.valid?
        time = Time.utc(2026, 12, 2) - seconds - 1
        Array.new(4) { time = task.next_time_after(time) }
      end
      assert_equal [ seconds ] * 3, times.sort.first(4).each_cons(2).map { |a, b| b - a }, interval
    end
  end

  test "running scheduler reloads changed intervals, removes both offsets and respects pauses after restart" do
    with_paypal_env(PAYPAL_CHECKOUT_ENABLED: "true") do
      travel_to Time.utc(2026, 12, 1, 12, 0, 1) do
        RecurringJobScheduler.sync_all
        scheduler = SolidQueue::Scheduler::RecurringSchedule.new([], dynamic_tasks_enabled: true)
        begin
          scheduler.schedule_tasks
          assert_equal 7, scheduler.scheduled_tasks.size
          checkout = JobSchedule.for(JobSchedule::CHECKOUT)
          checkout.update!(interval: "10m")
          RecurringJobScheduler.sync(checkout.key)
          scheduler.reschedule_dynamic_tasks
          assert_equal 6, scheduler.scheduled_tasks.size
          assert_not_includes scheduler.task_keys, "#{checkout.key}_offset"
          assert_equal "*/10 * * * *", scheduler.configured_tasks.find { |t| t.key == checkout.key }.schedule
          checkout.update!(interval: "150s")
          RecurringJobScheduler.sync(checkout.key)
          scheduler.reschedule_dynamic_tasks
          assert_equal 7, scheduler.scheduled_tasks.size
          JobSchedule.all.each { |row| row.update!(enabled: false) }
          RecurringJobScheduler.sync_all
          scheduler.reschedule_dynamic_tasks
          assert_empty scheduler.scheduled_tasks
          RecurringJobScheduler.sync_all
          assert_empty SolidQueue::RecurringTask.dynamic
        ensure
          scheduler.unschedule_tasks
        end
      end
    end
  end
end

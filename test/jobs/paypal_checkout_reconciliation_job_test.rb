require "test_helper"
require_relative "../support/paypal_payout_test_helper"

class PaypalCheckoutReconciliationJobTest < ActiveSupport::TestCase
  include PaypalPayoutTestHelper

  test "checkout runs every 150 seconds across hour boundaries" do
    with_paypal_env(PAYPAL_CHECKOUT_ENABLED: "true") do
      each_schedule do |tasks|
        checkout = tasks.select { |task| task.class_name == "PaypalCheckoutReconciliationJob" }
        assert_equal 2, checkout.size
        checkout.each { |task| assert task.valid?, task.errors.full_messages.join(", ") }

        start = Time.utc(2026, 12, 1, 11, 55)
        runs = checkout.flat_map do |task|
          time = start - 1
          Array.new(26) { time = task.next_time_after(time) }
        end
        assert_equal Array.new(52) { |i| start + i * 150 }, runs.sort
      end
    end
  end

  test "disabled or unset checkout leaves only payout reconciliation scheduled for PayPal" do
    [ "false", nil ].each do |flag|
      with_paypal_env(PAYPAL_CHECKOUT_ENABLED: flag) do
        each_schedule do |tasks|
          assert_not_includes tasks.map(&:class_name), "PaypalCheckoutReconciliationJob"
          assert_equal "every 15 minutes", tasks.find { |task| task.class_name == "PaypalPayoutReconciliationJob" }.schedule
        end
      end
    end
  end

  test "Solid Queue responds to Finance changes without reloading the schedule" do
    previous_adapter = PaypalCheckoutReconciliationJob.queue_adapter
    PaypalCheckoutReconciliationJob.queue_adapter = :solid_queue
    with_paypal_env(PAYPAL_CHECKOUT_ENABLED: "true") do
      settings = SiteSetting.current
      user = users(:sam)
      each_schedule do |tasks, index|
        task = tasks.find { |entry| entry.class_name == "PaypalCheckoutReconciliationJob" }
        time = Time.utc(2026, 12, 1, 11, 55) + index.hours
        tick = -> { task.enqueue(at: time += 5.minutes) }

        assert_no_difference [ "SolidQueue::Job.count", "SolidQueue::RecurringExecution.count" ], &tick
        settings.update!(payment_provider: "paypal")
        assert_difference "SolidQueue::Job.count", 1, &tick
        settings.update!(payment_provider: "stripe")
        user.update!(payment_provider: "paypal")
        assert_difference "SolidQueue::Job.count", 1, &tick
        with_paypal_env(PAYPAL_CHECKOUT_ENABLED: "false") do
          assert_no_difference "SolidQueue::Job.count", &tick
        end
        user.update!(payment_provider: nil)
        assert_no_difference "SolidQueue::Job.count", &tick
      end
    end
  ensure
    PaypalCheckoutReconciliationJob.queue_adapter = previous_adapter
  end

  private

  def each_schedule
    config = ActiveSupport::ConfigurationFile.parse(Rails.root.join("config/recurring.yml"))
    %w[production staging].each_with_index do |environment, index|
      tasks = config.fetch(environment).map do |key, options|
        SolidQueue::RecurringTask.from_configuration(key, **options.symbolize_keys)
      end
      yield tasks, index
    end
  end
end

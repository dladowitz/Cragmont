class CampsiteRepaymentReminderJob < ApplicationJob
  retry_on Stripe::APIConnectionError, wait: 15.minutes, attempts: 3

  def perform(id, previous_count = 0)
    record = CampsiteCancellation.find_by(id: id)
    return unless record && eligible?(record, previous_count)

    # Check for a completed payment if the webhook or browser return was missed.
    CampsiteRepayment.new(record).verify!(record.stripe_session_id) if record.stripe_session_id?
    record.with_lock do
      next unless eligible?(record, previous_count)

      CampsiteCancellationMailer.with(cancellation: record).repayment_reminder.deliver_now
      record.update!(reminders_sent: previous_count + 1)
      if record.reminders_enabled?
        self.class.set(wait: CampsiteCancellation::REMINDER_INTERVAL).perform_later(id, record.reminders_sent)
      end
    end
  end

  private

  def eligible?(record, previous_count)
    record.confirmed_at? && record.reminders_sent == previous_count &&
      record.reminders_enabled? && record.holder_available?
  end
end

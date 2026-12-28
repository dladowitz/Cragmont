class CampsiteCancellationReminderJob < ApplicationJob
  def perform(id, previous_count = 0)
    record = CampsiteCancellation.find_by(id: id)
    return unless record

    record.with_lock do
      next if record.confirmed_at? || record.cancellation_reminders_sent != previous_count
      next unless record.reminders_enabled? && record.holder_available?

      CampsiteCancellationMailer.with(cancellation: record).cancellation_reminder.deliver_now
      record.update!(cancellation_reminders_sent: previous_count + 1)
      record.schedule_cancellation_reminder
    end
  end
end

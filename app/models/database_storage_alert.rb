class DatabaseStorageAlert < ApplicationRecord
  belongs_to :user

  def deliver_once(storage)
    with_lock do
      today = TripCalendar::TIME_ZONE.today
      next if last_sent_on == today

      recipient = user.reload
      next unless recipient.super_admin? && recipient.email.present?

      DatabaseStorageMailer.warning(recipient, storage).deliver_now
      update!(last_sent_on: today)
    end
  end
end

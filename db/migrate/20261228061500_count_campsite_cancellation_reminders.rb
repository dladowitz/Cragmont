class CountCampsiteCancellationReminders < ActiveRecord::Migration[8.1]
  def change
    add_column :campsite_cancellations, :cancellation_reminders_sent, :integer, default: 0, null: false
  end
end

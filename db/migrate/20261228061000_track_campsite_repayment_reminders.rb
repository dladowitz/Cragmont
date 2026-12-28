class TrackCampsiteRepaymentReminders < ActiveRecord::Migration[8.1]
  def change
    add_column :campsite_cancellations, :reminders_sent, :integer, default: 0, null: false
    add_column :campsite_cancellations, :reminders_stopped_at, :datetime
  end
end

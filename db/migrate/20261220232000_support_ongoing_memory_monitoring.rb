class SupportOngoingMemoryMonitoring < ActiveRecord::Migration[8.1]
  def change
    change_column_null :memory_recordings, :ends_at, true
    add_column :memory_recordings, :stopped_at, :datetime
    add_index :memory_recordings, "(1)", unique: true, where: "ends_at IS NULL", name: "one_rolling_memory_history"
  end
end

class CreateJobSchedules < ActiveRecord::Migration[8.1]
  def change
    create_table :job_schedules do |t|
      t.string :key, null: false, index: { unique: true }
      t.boolean :enabled, default: true, null: false
      t.string :interval, null: false
      t.timestamps
    end
  end
end

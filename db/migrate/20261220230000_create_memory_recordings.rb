class CreateMemoryRecordings < ActiveRecord::Migration[8.1]
  def change
    create_table :memory_recordings do |t|
      t.datetime :started_at, null: false
      t.datetime :ends_at, null: false, index: true
    end

    create_table :memory_samples do |t|
      t.references :memory_recording, null: false, foreign_key: { on_delete: :cascade }, index: false
      t.integer :slot, null: false
      t.datetime :captured_at, null: false
      t.jsonb :reading, null: false
      t.index [ :memory_recording_id, :slot ], unique: true
    end

    add_column :site_settings, :database_limit_bytes, :bigint
  end
end

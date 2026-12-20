class CreateDatabaseStorageAlerts < ActiveRecord::Migration[8.1]
  def change
    create_table :database_storage_alerts do |t|
      t.references :user, null: false, index: { unique: true }, foreign_key: { on_delete: :cascade }
      t.date :last_sent_on
    end
  end
end

class AddAccountDeletionToUsers < ActiveRecord::Migration[8.1]
  def change
    add_column :users, :deleted_at, :datetime
    add_column :users, :session_version, :integer, null: false, default: 0
    add_index :users, :deleted_at, where: "deleted_at IS NOT NULL"
  end
end

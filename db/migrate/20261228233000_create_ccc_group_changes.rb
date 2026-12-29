class CreateCccGroupChanges < ActiveRecord::Migration[8.1]
  def change
    create_table :ccc_group_changes do |t|
      # Retain historical IDs without blocking permanent account deletion.
      t.bigint :user_id, null: false
      t.bigint :requested_by_id, null: false
      t.boolean :add_member, null: false
      t.string :address_fingerprint, null: false
      t.string :status, default: "pending", null: false
      t.integer :attempts, default: 0, null: false
      t.timestamps
    end
    add_index :ccc_group_changes, [ :user_id, :id ]
    add_index :ccc_group_changes, :user_id, unique: true, where: "status = 'pending'"
  end
end

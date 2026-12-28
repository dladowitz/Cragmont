class CreateCampsiteAcknowledgments < ActiveRecord::Migration[8.1]
  def change
    create_table :campsite_acknowledgments do |t|
      t.references :user, null: false, index: false, foreign_key: { on_delete: :cascade }
      t.references :campsite, null: false, foreign_key: { on_delete: :cascade }
      t.timestamps
      t.index [ :user_id, :campsite_id ], unique: true
    end
  end
end

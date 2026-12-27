class CreateReimbursementSubscriptions < ActiveRecord::Migration[8.1]
  def change
    create_table :reimbursement_subscriptions do |t|
      t.references :user, null: false, foreign_key: { on_delete: :cascade }
      t.string :inbox, null: false
      t.timestamps
      t.index [ :inbox, :user_id ], unique: true
      t.check_constraint "inbox IN ('campsite_review', 'finance')"
    end

    add_column :reimbursement_requests, :finance_review_started_at, :datetime
  end
end

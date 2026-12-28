class CreateCampsiteCancellations < ActiveRecord::Migration[8.1]
  def change
    create_table :campsite_cancellations do |t|
      t.references :campsite, null: false, foreign_key: true, index: { unique: true }
      t.references :reimbursement_attempt, foreign_key: { to_table: :campsite_reimbursement_attempts }
      t.references :holder, foreign_key: { to_table: :users, on_delete: :nullify }
      t.references :requested_by, foreign_key: { to_table: :users, on_delete: :nullify }
      t.references :reviewed_by, foreign_key: { to_table: :users, on_delete: :nullify }
      t.integer :reimbursed_cents, null: false
      t.integer :estimated_cents, null: false
      t.datetime :confirmed_at
      t.datetime :no_refund_reported_at
      t.datetime :reviewed_at
      t.integer :checkout_cents
      t.integer :checkout_version, default: 0, null: false
      t.string :stripe_session_id, index: { unique: true }
      t.string :stripe_payment_intent_id, index: { unique: true }
      t.integer :returned_cents
      t.datetime :paid_at
      t.timestamps
      t.check_constraint "estimated_cents BETWEEN 0 AND reimbursed_cents AND checkout_cents BETWEEN 50 AND reimbursed_cents",
        name: "cancellation_amounts"
      t.check_constraint <<~SQL.squish, name: "cancellation_settlement"
        (paid_at IS NULL AND returned_cents IS NULL AND stripe_payment_intent_id IS NULL)
        OR (paid_at IS NOT NULL AND returned_cents IS NOT NULL AND checkout_cents IS NOT NULL
          AND returned_cents = checkout_cents AND stripe_payment_intent_id IS NOT NULL
          AND stripe_session_id IS NOT NULL AND no_refund_reported_at IS NULL)
      SQL
    end
  end
end

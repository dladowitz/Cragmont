class CreateCampsiteReimbursements < ActiveRecord::Migration[8.1]
  def up
    create_table :payout_destinations do |t|
      t.references :user, null: false, index: { unique: true }, foreign_key: { on_delete: :cascade }
      t.string :wallet, null: false
      t.text :identifier, null: false
      t.datetime :confirmed_at, null: false
      t.timestamps
    end

    create_table :campsite_reimbursements do |t|
      t.references :campsite, null: false, index: { unique: true }, foreign_key: true
      t.timestamps
    end

    create_table :campsite_reimbursement_attempts do |t|
      t.references :campsite_reimbursement, null: false, index: { name: "index_reimbursement_attempts_on_reimbursement" }, foreign_key: true
      t.references :recipient, foreign_key: { to_table: :users, on_delete: :nullify }
      t.references :initiated_by, foreign_key: { to_table: :users, on_delete: :nullify }
      t.references :manual_sender, foreign_key: { to_table: :users, on_delete: :nullify }
      t.string :recipient_name
      t.string :initiator_name
      t.string :manual_sender_name
      t.string :trip_name, null: false
      t.string :site_label, null: false
      t.integer :amount_cents, null: false
      t.string :currency, default: "USD", null: false
      t.string :source, null: false
      t.string :method, null: false
      t.string :status, null: false
      t.text :destination_identifier
      t.datetime :destination_confirmed_at
      t.string :paypal_environment
      t.string :sender_batch_id
      t.string :sender_item_id
      t.string :request_id
      t.string :provider_batch_id
      t.string :provider_item_id
      t.string :provider_transaction_id
      t.string :provider_status
      t.integer :provider_fee_cents
      t.string :failure_code
      t.string :provider_debug_id
      t.datetime :submitted_at
      t.datetime :last_submitted_at
      t.datetime :completed_at
      t.string :manual_reference
      t.text :manual_notes
      t.timestamps
    end

    add_check_constraint :campsite_reimbursement_attempts, "amount_cents >= 0 AND currency = 'USD'", name: "campsite_reimbursement_usd_amount"
    add_index :campsite_reimbursement_attempts, :campsite_reimbursement_id, unique: true,
      where: "status IN ('queued', 'processing', 'unclaimed', 'held', 'blocked', 'succeeded')",
      name: "index_reimbursement_attempts_on_single_payment"
    %i[sender_batch_id sender_item_id request_id provider_batch_id provider_item_id].each do |column|
      add_index :campsite_reimbursement_attempts, column, unique: true, name: "index_reimbursement_attempts_on_#{column}"
    end
    add_index :campsite_reimbursement_attempts, [ :source, :status ], name: "index_reimbursement_attempts_on_source_status"

    create_table :campsite_reimbursement_notices do |t|
      t.references :campsite_reimbursement_attempt, null: false,
        index: false, foreign_key: true
      t.string :status, null: false
      t.datetime :delivered_at
      t.timestamps
    end
    add_index :campsite_reimbursement_notices, [ :campsite_reimbursement_attempt_id, :status ],
      unique: true, name: "index_reimbursement_notices_on_attempt_status"

    execute <<~SQL
      INSERT INTO campsite_reimbursements (campsite_id, created_at, updated_at)
      SELECT id, CURRENT_TIMESTAMP, CURRENT_TIMESTAMP
      FROM campsites WHERE registration_reimbursed_at IS NOT NULL
    SQL

    execute <<~SQL
      INSERT INTO campsite_reimbursement_attempts
        (campsite_reimbursement_id, recipient_id, manual_sender_id, initiated_by_id,
         recipient_name, manual_sender_name, initiator_name, trip_name, site_label, amount_cents,
         source, method, status, manual_notes, completed_at, created_at, updated_at)
      SELECT r.id, c.registered_by_id, c.registration_reimbursed_by_id, c.registration_reimbursement_recorded_by_id,
         NULLIF(CONCAT_WS(' ', recipient.first_name, recipient.last_name), ''),
         NULLIF(CONCAT_WS(' ', sender.first_name, sender.last_name), ''),
         NULLIF(CONCAT_WS(' ', actor.first_name, actor.last_name), ''),
         t.name, CONCAT(g.name, ' site ', c.site_number), c.registration_fee_cents,
         'manual', COALESCE(NULLIF(c.registration_reimbursement_method, ''), 'other'),
         'succeeded', c.registration_reimbursement_notes, c.registration_reimbursed_at,
         CURRENT_TIMESTAMP, CURRENT_TIMESTAMP
      FROM campsite_reimbursements r
      JOIN campsites c ON c.id = r.campsite_id
      JOIN trips t ON t.id = c.trip_id
      JOIN campgrounds g ON g.id = c.campground_id
      LEFT JOIN users recipient ON recipient.id = c.registered_by_id
      LEFT JOIN users sender ON sender.id = c.registration_reimbursed_by_id
      LEFT JOIN users actor ON actor.id = c.registration_reimbursement_recorded_by_id
    SQL
  end

  def down
    raise ActiveRecord::IrreversibleMigration, "Preserve the reimbursement audit ledger."
  end
end

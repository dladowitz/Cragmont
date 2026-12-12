class TrackReimbursementRequestAdmins < ActiveRecord::Migration[8.1]
  def change
    add_reference :reimbursement_requests, :last_confirmed_by, foreign_key: { to_table: :users, on_delete: :nullify }
    add_reference :reimbursement_requests, :campsite_created_by, foreign_key: { to_table: :users, on_delete: :nullify }

    # Earlier checks store reviewer IDs without an order. Only a single reviewer is unambiguous.
    reversible do |dir|
      dir.up do
        execute <<~SQL
          UPDATE reimbursement_requests AS requests
          SET last_confirmed_by_id = users.id
          FROM users
          WHERE users.id::text = (
            SELECT MIN(value)
            FROM jsonb_each_text(requests.field_confirmations)
            HAVING COUNT(DISTINCT value) = 1
          )
        SQL
      end
    end
  end
end

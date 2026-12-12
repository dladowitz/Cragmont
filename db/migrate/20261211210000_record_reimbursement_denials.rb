class RecordReimbursementDenials < ActiveRecord::Migration[8.1]
  def change
    add_reference :reimbursement_requests, :denied_by, foreign_key: { to_table: :users, on_delete: :nullify }
    add_column :reimbursement_requests, :denied_at, :datetime
  end
end

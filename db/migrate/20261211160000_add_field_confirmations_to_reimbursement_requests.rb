class AddFieldConfirmationsToReimbursementRequests < ActiveRecord::Migration[8.1]
  def change
    add_column :reimbursement_requests, :field_confirmations, :jsonb, null: false, default: {}
  end
end

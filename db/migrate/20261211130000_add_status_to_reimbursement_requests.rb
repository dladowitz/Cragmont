class AddStatusToReimbursementRequests < ActiveRecord::Migration[8.1]
  def change
    add_column :reimbursement_requests, :status, :string, null: false, default: "pending"
  end
end

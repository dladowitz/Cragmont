class AddDenialReasonToReimbursementRequests < ActiveRecord::Migration[8.1]
  def change
    add_column :reimbursement_requests, :denial_reason, :text
  end
end

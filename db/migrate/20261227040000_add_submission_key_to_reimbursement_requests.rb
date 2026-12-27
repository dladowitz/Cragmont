class AddSubmissionKeyToReimbursementRequests < ActiveRecord::Migration[8.1]
  def change
    add_column :reimbursement_requests, :submission_key, :uuid
    add_index :reimbursement_requests, [ :user_id, :submission_key ], unique: true,
      where: "submission_key IS NOT NULL"
  end
end

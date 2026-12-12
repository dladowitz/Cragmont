class AddCampsiteNumberToReimbursementRequests < ActiveRecord::Migration[8.1]
  def change
    add_column :reimbursement_requests, :campsite_number, :string
  end
end

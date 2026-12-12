class LinkReimbursementRequestsToCampsites < ActiveRecord::Migration[8.1]
  def change
    add_reference :reimbursement_requests, :campsite, index: { unique: true }, foreign_key: { on_delete: :nullify }
  end
end

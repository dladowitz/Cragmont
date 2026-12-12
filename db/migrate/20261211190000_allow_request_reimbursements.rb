class AllowRequestReimbursements < ActiveRecord::Migration[8.1]
  def change
    change_column_null :campsite_reimbursements, :campsite_id, true
    add_reference :campsite_reimbursements, :reimbursement_request, index: { unique: true },
      foreign_key: { on_delete: :nullify }
    # Account deletion can remove the request while retaining the payment audit trail.
    add_check_constraint :campsite_reimbursements, "campsite_id IS NULL OR reimbursement_request_id IS NULL",
      name: "single_reimbursement_owner"
  end
end

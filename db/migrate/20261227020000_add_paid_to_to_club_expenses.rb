class AddPaidToToClubExpenses < ActiveRecord::Migration[8.1]
  def change
    add_column :reimbursement_requests, :paid_to, :string, limit: 255
    add_check_constraint :reimbursement_requests, "request_type = 'club_expense' OR paid_to IS NULL",
      name: "only_club_expenses_have_paid_to"

    add_column :campsite_reimbursement_attempts, :expense_paid_to, :string, limit: 255
    add_check_constraint :campsite_reimbursement_attempts, "expense_date IS NOT NULL OR expense_paid_to IS NULL",
      name: "only_expense_attempts_have_paid_to"
  end
end

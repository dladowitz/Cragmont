class ExpandClubExpenseDescriptions < ActiveRecord::Migration[8.1]
  def up
    change_column :reimbursement_requests, :description, :string, limit: 1000
    change_column :campsite_reimbursement_attempts, :expense_description, :string, limit: 1000
  end

  def down
    if select_value("SELECT EXISTS (SELECT 1 FROM reimbursement_requests WHERE length(description) > 255)") ||
        select_value("SELECT EXISTS (SELECT 1 FROM campsite_reimbursement_attempts WHERE length(expense_description) > 255)")
      raise ActiveRecord::IrreversibleMigration, "Shortening the columns would lose expense descriptions."
    end

    change_column :reimbursement_requests, :description, :string, limit: 255
    change_column :campsite_reimbursement_attempts, :expense_description, :string, limit: 255
  end
end

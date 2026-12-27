class SupportClubExpenseReimbursements < ActiveRecord::Migration[8.1]
  def change
    add_column :reimbursement_requests, :request_type, :string, null: false, default: "campsite_registration"
    add_column :reimbursement_requests, :expense_date, :date
    add_column :reimbursement_requests, :description, :string, limit: 255
    change_column_null :reimbursement_requests, :campground_id, true
    change_column_null :reimbursement_requests, :arrival_date, true
    change_column_null :reimbursement_requests, :checkout_date, true
    add_check_constraint :reimbursement_requests, <<~SQL.squish, name: "reimbursement_request_details"
      (request_type = 'campsite_registration' AND campground_id IS NOT NULL
        AND arrival_date IS NOT NULL AND checkout_date IS NOT NULL
        AND expense_date IS NULL AND description IS NULL)
      OR
      (request_type = 'club_expense' AND expense_date IS NOT NULL AND description IS NOT NULL
        AND campground_id IS NULL AND campsite_id IS NULL AND campsite_created_by_id IS NULL
        AND arrival_date IS NULL AND checkout_date IS NULL
        AND campsite_number IS NULL AND registration_number IS NULL)
    SQL

    # Preserve a self-contained payment snapshot even if the request is later removed.
    add_column :campsite_reimbursement_attempts, :expense_date, :date
    add_column :campsite_reimbursement_attempts, :expense_description, :string, limit: 255
    change_column_null :campsite_reimbursement_attempts, :trip_name, true
    change_column_null :campsite_reimbursement_attempts, :site_label, true
    add_check_constraint :campsite_reimbursement_attempts, <<~SQL.squish, name: "reimbursement_attempt_details"
      (trip_name IS NOT NULL AND site_label IS NOT NULL AND expense_date IS NULL AND expense_description IS NULL)
      OR
      (trip_name IS NULL AND site_label IS NULL AND expense_date IS NOT NULL AND expense_description IS NOT NULL)
    SQL
  end
end

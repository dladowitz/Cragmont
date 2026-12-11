class AddVenmoRecipientTypeToPayouts < ActiveRecord::Migration[8.1]
  def change
    add_column :payout_destinations, :venmo_recipient_type, :string
    add_column :campsite_reimbursement_attempts, :venmo_recipient_type, :string
  end
end

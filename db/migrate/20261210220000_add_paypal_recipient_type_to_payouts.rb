class AddPaypalRecipientTypeToPayouts < ActiveRecord::Migration[8.1]
  def change
    add_column :payout_destinations, :paypal_recipient_type, :string
    add_column :campsite_reimbursement_attempts, :paypal_recipient_type, :string
  end
end

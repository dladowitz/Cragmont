class AddPaypalItemDescriptionToCampsiteSignupPayments < ActiveRecord::Migration[8.1]
  def change
    add_column :campsite_signup_payments, :paypal_item_description, :string, limit: 127
  end
end

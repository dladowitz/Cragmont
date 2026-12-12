class AddPaypalVenmoChoice < ActiveRecord::Migration[8.1]
  def change
    %i[site_settings users campsite_signup_payments].each do |table|
      add_column table, :paypal_venmo_enabled, :boolean, default: false, null: false
    end
    add_column :payment_provider_changes, :previous_paypal_venmo_enabled, :boolean
    add_column :payment_provider_changes, :new_paypal_venmo_enabled, :boolean
  end
end

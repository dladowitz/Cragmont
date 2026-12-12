class AddPaypalCardModes < ActiveRecord::Migration[8.1]
  def change
    %i[site_settings users campsite_signup_payments].each do |table|
      add_column table, :paypal_card_mode, :string
      add_check_constraint table, "paypal_card_mode IN ('wallet', 'guest', 'advanced')", name: "#{table}_valid_paypal_card_mode"
    end
    add_column :payment_provider_changes, :previous_paypal_card_mode, :string
    add_column :payment_provider_changes, :new_paypal_card_mode, :string
  end
end

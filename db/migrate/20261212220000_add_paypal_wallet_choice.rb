class AddPaypalWalletChoice < ActiveRecord::Migration[8.1]
  def change
    %i[site_settings users campsite_signup_payments].each do |table|
      add_column table, :paypal_wallet_enabled, :boolean, default: false, null: false
      reversible do |dir|
        dir.up { execute "UPDATE #{table} SET paypal_wallet_enabled = TRUE WHERE paypal_card_mode = 'wallet'" }
      end
    end
    add_column :payment_provider_changes, :previous_paypal_wallet_enabled, :boolean
    add_column :payment_provider_changes, :new_paypal_wallet_enabled, :boolean
  end
end

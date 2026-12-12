class AddPaypalCheckout < ActiveRecord::Migration[8.1]
  def change
    add_column :site_settings, :payment_provider, :string, null: false, default: "stripe"
    add_column :users, :payment_provider, :string
    %i[site_settings users].each do |table|
      add_check_constraint table, "payment_provider IN ('stripe', 'paypal')", name: "#{table}_valid_payment_provider"
    end
    create_table :payment_provider_changes do |t|
      t.bigint :actor_id, null: false
      t.bigint :user_id
      t.string :previous_provider
      t.string :new_provider
      t.timestamps
    end

    change_table :campsite_signup_payments do |t|
      t.string :paypal_environment
      t.string :paypal_order_id, index: { unique: true }
      t.string :paypal_capture_id, index: { unique: true }
      t.uuid :paypal_request_id, index: { unique: true }
      t.datetime :paypal_capture_started_at
      t.integer :paypal_processing_fee_cents
    end
    change_table :campsite_signup_payment_refunds do |t|
      t.string :paypal_refund_id, index: { unique: true }
      t.uuid :paypal_request_id, index: { unique: true }
      t.datetime :paypal_submitted_at
    end
  end
end

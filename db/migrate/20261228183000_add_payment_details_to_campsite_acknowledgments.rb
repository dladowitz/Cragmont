class AddPaymentDetailsToCampsiteAcknowledgments < ActiveRecord::Migration[8.1]
  def change
    # Existing private checkmarks predate both fields.
    add_column :campsite_acknowledgments, :payer_name, :string, limit: 100
    add_column :campsite_acknowledgments, :payment_method, :string
  end
end

class AddCampsiteProcessingFees < ActiveRecord::Migration[8.1]
  def change
    add_column :site_settings, :charge_member_processing_fee, :boolean, null: false, default: false
    add_column :site_settings, :charge_non_member_processing_fee, :boolean, null: false, default: false
  end
end

class LinkCampsiteAcknowledgmentsToPayers < ActiveRecord::Migration[8.1]
  def change
    add_reference :campsite_acknowledgments, :payer, foreign_key: { to_table: :users, on_delete: :nullify }
  end
end

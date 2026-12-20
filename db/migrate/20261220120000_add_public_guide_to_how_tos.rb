class AddPublicGuideToHowTos < ActiveRecord::Migration[8.1]
  def change
    add_column :how_tos, :public_guide, :boolean, null: false, default: false
  end
end

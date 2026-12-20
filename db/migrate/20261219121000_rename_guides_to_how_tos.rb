class RenameGuidesToHowTos < ActiveRecord::Migration[8.1]
  def change
    rename_table :guides, :how_tos
    rename_table :guide_images, :how_to_images
    rename_column :how_to_images, :guide_id, :how_to_id
  end
end

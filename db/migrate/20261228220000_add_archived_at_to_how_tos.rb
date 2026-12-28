class AddArchivedAtToHowTos < ActiveRecord::Migration[8.1]
  def change
    add_column :how_tos, :archived_at, :datetime
    add_check_constraint :how_tos, "archived_at IS NULL OR NOT published", name: "archived_guides_unpublished"
  end
end

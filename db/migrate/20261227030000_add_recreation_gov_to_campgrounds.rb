class AddRecreationGovToCampgrounds < ActiveRecord::Migration[8.1]
  def change
    add_column :campgrounds, :recreation_gov, :boolean, default: false, null: false
  end
end

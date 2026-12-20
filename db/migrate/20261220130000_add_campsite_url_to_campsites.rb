class AddCampsiteUrlToCampsites < ActiveRecord::Migration[8.1]
  def change
    add_column :campsites, :campsite_url, :string
  end
end

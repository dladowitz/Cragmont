class AllowAttachedHowToImages < ActiveRecord::Migration[8.1]
  def change
    change_column_null :how_to_images, :png, true
  end
end

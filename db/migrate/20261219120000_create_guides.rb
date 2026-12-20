class CreateGuides < ActiveRecord::Migration[8.1]
  def change
    create_table :guides do |t|
      t.jsonb :draft, null: false
      t.jsonb :published
      t.integer :lock_version, null: false, default: 0
      t.timestamps
    end

    create_table :guide_images do |t|
      t.references :guide, null: false, foreign_key: true
      t.binary :png, null: false
    end
  end
end

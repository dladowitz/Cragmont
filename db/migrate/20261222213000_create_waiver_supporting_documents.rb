class CreateWaiverSupportingDocuments < ActiveRecord::Migration[8.1]
  def change
    create_table :waiver_supporting_documents do |t|
      t.references :waiver_version, null: false, foreign_key: true
      t.bigint :uploader_id
      t.string :uploader_name, null: false
      t.timestamps
    end
  end
end

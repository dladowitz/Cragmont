class VersionAndRetainWaivers < ActiveRecord::Migration[8.1]
  # Later versions of the application validate fields added by subsequent migrations.
  class ImportedVersion < ActiveRecord::Base
    self.table_name = "waiver_versions"
  end

  def up
    create_table :waiver_versions do |t|
      t.integer :major, null: false
      t.integer :minor, null: false
      t.text :acknowledgement
      t.text :release
      t.text :description
      t.text :authors
      t.text :lawyers
      t.text :reviewers
      t.decimal :legal_cost, precision: 12, scale: 2
      t.datetime :published_at
      t.bigint :publisher_id
      t.string :publisher_name
      t.integer :lock_version, null: false, default: 0
      t.timestamps
      t.index [ :major, :minor ], unique: true
      t.index :major, unique: true, where: "published_at IS NULL", name: "one_draft_per_major"
    end

    create_table :waiver_resets do |t|
      t.bigint :admin_id, null: false
      t.string :admin_name, null: false
      t.timestamps
    end

    add_reference :waivers, :waiver_version, foreign_key: true
    add_reference :waivers, :waiver_reset, foreign_key: true
    add_column :waivers, :signer_email, :string
    add_column :waivers, :signer_key, :bigint
    change_column_null :waivers, :user_id, true

    original = ImportedVersion.create!(major: 1, minor: 0, description: "Original Cragmont waiver",
      acknowledgement: TripSignupWaiver.acknowledgement_text, release: TripSignupWaiver.text,
      published_at: Time.current, publisher_name: "Imported from Cragmont")
    ImportedVersion.create!(major: 2, minor: 0)
    execute <<~SQL
      UPDATE waivers w SET
        signer_key = w.user_id,
        signer_email = u.email,
        waiver_signer_name = COALESCE(NULLIF(w.waiver_signer_name, ''), concat_ws(' ', u.first_name, u.last_name)),
        waiver_version_id = CASE WHEN w.waiver_text = #{connection.quote(original.release)}
          AND w.waiver_acknowledgement_text = #{connection.quote(original.acknowledgement)} THEN #{original.id} END
      FROM users u WHERE u.id = w.user_id
    SQL
    change_column_null :waivers, :signer_key, false
    add_index :waivers, :signer_key

    # Older signed records only stored the children on the associated signup.
    execute <<~SQL
      INSERT INTO waiver_minors (waiver_id, first_name, last_name, age, relationship, created_at, updated_at)
      SELECT w.id, m.first_name, m.last_name, m.age, m.relationship, CURRENT_TIMESTAMP, CURRENT_TIMESTAMP
      FROM waivers w JOIN campsite_signup_minors m ON m.campsite_signup_id = w.campsite_signup_id
      WHERE w.waiver_type = 'trip_minor' AND NOT EXISTS (SELECT 1 FROM waiver_minors wm WHERE wm.waiver_id = w.id)
    SQL
  end

  def down
    raise ActiveRecord::IrreversibleMigration, "A rollback would discard published versions and archived signer identities."
  end
end

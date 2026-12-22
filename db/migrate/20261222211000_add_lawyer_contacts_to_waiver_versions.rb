class AddLawyerContactsToWaiverVersions < ActiveRecord::Migration[8.1]
  def change
    add_column :waiver_versions, :lawyer_contacts, :jsonb, default: [], null: false
  end
end

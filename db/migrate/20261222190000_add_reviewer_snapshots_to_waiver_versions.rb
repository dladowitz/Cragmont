class AddReviewerSnapshotsToWaiverVersions < ActiveRecord::Migration[8.1]
  def change
    add_column :waiver_versions, :reviewer_snapshots, :jsonb, null: false, default: []
  end
end

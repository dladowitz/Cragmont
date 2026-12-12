class SyncPaidReimbursementRequests < ActiveRecord::Migration[8.1]
  def up
    # Match Campsite#reimbursement_completed_at, including sites predating payout attempts.
    execute <<~SQL
      UPDATE reimbursement_requests AS requests
      SET status = 'paid', updated_at = CURRENT_TIMESTAMP
      FROM campsites AS sites
      WHERE requests.campsite_id = sites.id AND requests.status = 'pending'
        AND COALESCE((
          SELECT attempts.status = 'succeeded' AND attempts.completed_at IS NOT NULL
          FROM campsite_reimbursements AS reimbursements
          JOIN campsite_reimbursement_attempts AS attempts
            ON attempts.campsite_reimbursement_id = reimbursements.id
          WHERE reimbursements.campsite_id = sites.id
          ORDER BY attempts.id DESC
          LIMIT 1
        ), sites.registration_reimbursed_at IS NOT NULL)
    SQL
  end

  def down
    # Preserve paid statuses on rollback to avoid reopening settled requests.
  end
end

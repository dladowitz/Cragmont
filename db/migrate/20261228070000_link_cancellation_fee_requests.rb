class LinkCancellationFeeRequests < ActiveRecord::Migration[8.1]
  def change
    add_reference :reimbursement_requests, :campsite_cancellation, foreign_key: true,
      index: { unique: true, where: "campsite_cancellation_id IS NOT NULL AND status <> 'withdrawn'",
               name: "one_active_fee_request_per_cancellation" }
  end
end

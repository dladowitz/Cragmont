class PaypalPayoutReconciliationJob < ApplicationJob
  def perform
    if PaypalPayoutsClient.configured?
      CampsiteReimbursementAttempt.automated.active.where(paypal_environment: PaypalPayoutsClient.environment).find_each do |attempt|
        if attempt.provider_batch_id || attempt.provider_item_id
          PaypalPayoutSyncJob.perform_later(attempt_id: attempt.id)
        elsif PaypalPayoutsClient.sending_enabled? && attempt.status.in?(%w[queued processing])
          PaypalPayoutJob.perform_later(attempt.id)
        end
      end
    end

    CampsiteReimbursementNotice.where(delivered_at: nil).find_each do |notice|
      CampsiteReimbursementNoticeJob.perform_later(notice.id)
    end
  end
end

class PaypalPayoutReconciliationJob < ApplicationJob
  before_enqueue { throw :abort unless reconciliation_enabled?(arguments.first&.fetch(:manual, false)) }

  def perform(manual: false)
    return unless reconciliation_enabled?(manual)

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

  private

  def reconciliation_enabled?(manual)
    return PaypalPayoutsClient.sending_enabled? if manual

    PaypalPayoutsClient.payouts_flag_enabled? && JobSchedule.for(JobSchedule::PAYOUTS).enabled?
  end
end

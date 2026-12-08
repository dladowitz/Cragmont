class PaypalPayoutSyncJob < ApplicationJob
  retry_on PaypalPayoutsClient::Error, wait: :polynomially_longer, attempts: 5 do |_job, error|
    Rails.logger.warn("PayPal payout status sync unavailable (#{error.code}, #{error.debug_id})")
  end

  def perform(attempt_id: nil, item_id: nil, batch_id: nil, sender_item_id: nil, sender_batch_id: nil, environment: nil)
    return unless PaypalPayoutsClient.configured?
    return if environment && environment != PaypalPayoutsClient.environment

    @client = PaypalPayoutsClient.new
    attempt = find_attempt(attempt_id:, item_id:, batch_id:, sender_item_id:, sender_batch_id:)
    return unless attempt&.paypal_environment == PaypalPayoutsClient.environment

    attempt.with_lock do
      status = PaypalPayoutStatus.new(attempt)
      if (provider_item_id = attempt.provider_item_id || item_id)
        status.record_item!(@client.payout_item(provider_item_id))
      elsif (provider_batch_id = attempt.provider_batch_id || batch_id)
        status.record_batch!(@client.payout_batch(provider_batch_id))
      end
    end
  end

  private

  def find_attempt(attempt_id:, item_id:, batch_id:, sender_item_id:, sender_batch_id:)
    scope = CampsiteReimbursementAttempt.automated.where(paypal_environment: PaypalPayoutsClient.environment)
    return scope.find_by(id: attempt_id) if attempt_id

    attempt = scope.find_by(provider_item_id: item_id) if item_id
    attempt ||= scope.find_by(provider_batch_id: batch_id) if batch_id
    attempt ||= scope.find_by(sender_item_id: sender_item_id) if sender_item_id
    attempt ||= scope.find_by(sender_batch_id: sender_batch_id) if sender_batch_id
    return attempt if attempt

    # Recover an accepted submission if the app lost the POST response before saving the provider ID.
    if item_id
      key = @client.payout_item(item_id).dig("payout_item", "sender_item_id")
      scope.find_by(sender_item_id: key) if key.present?
    elsif batch_id
      key = @client.payout_batch(batch_id).dig("batch_header", "sender_batch_header", "sender_batch_id")
      scope.find_by(sender_batch_id: key) if key.present?
    end
  end
end

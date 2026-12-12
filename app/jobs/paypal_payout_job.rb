class PaypalPayoutJob < ApplicationJob
  RETRY_WINDOW = 24.hours
  IN_FLIGHT_WINDOW = 2.minutes

  def perform(attempt_id)
    attempt = CampsiteReimbursementAttempt.automated.find_by(id: attempt_id)
    return unless attempt && PaypalPayoutsClient.sending_enabled? && attempt.paypal_environment == PaypalPayoutsClient.environment

    first_submission = claim_submission(attempt)
    return if first_submission.nil?

    submit(attempt, first_submission:)
  end

  private

  def claim_submission(attempt)
    attempt.with_lock do
      return if !attempt.status.in?(%w[queued processing]) || attempt.provider_batch_id || attempt.provider_item_id
      return if attempt.last_submitted_at && attempt.last_submitted_at > IN_FLIGHT_WINDOW.ago
      return if attempt.failure_code == "SUBMISSION_MISMATCH"

      if attempt.submitted_at && attempt.submitted_at <= RETRY_WINDOW.ago
        attempt.update!(failure_code: "SUBMISSION_UNCONFIRMED")
        return
      end

      first_submission = attempt.submitted_at.nil?
      if first_submission
        request = attempt.campsite_reimbursement.payment_request
        if request && !request.ready_for_payment?
          attempt.update!(status: "canceled", failure_code: "REQUEST_UNCONFIRMED")
          return
        end
      end
      if first_submission && attempt.recipient_id.nil?
        attempt.update!(status: "canceled", failure_code: "RECIPIENT_REMOVED")
        return
      end
      attempt.update!(status: "processing", submitted_at: attempt.submitted_at || Time.current, last_submitted_at: Time.current)
      first_submission
    end
  end

  def submit(attempt, first_submission:)
    response = PaypalPayoutsClient.new.create_payout(attempt)
    header = response.fetch("batch_header", {})
    batch_id = header["payout_batch_id"].presence
    unless batch_id.to_s.match?(PaypalPayoutsClient::PROVIDER_ID)
      raise PaypalPayoutsClient::Error.new(code: "INVALID_PAYPAL_RESPONSE")
    end

    echoed_sender_id = header.dig("sender_batch_header", "sender_batch_id")
    record_batch_id(attempt, batch_id, header["batch_status"],
      mismatched: echoed_sender_id.present? && echoed_sender_id != attempt.sender_batch_id)
  rescue PaypalPayoutsClient::Error => error
    if error.duplicate_batch_id
      record_batch_id(attempt, error.duplicate_batch_id, nil)
    else
      attempt.with_lock do
        return if !attempt.active? || attempt.provider_batch_id || attempt.provider_item_id

        if first_submission && !error.retryable?
          PaypalPayoutStatus.new(attempt).reject!(error)
        else
          attempt.update!(failure_code: "SUBMISSION_UNCONFIRMED", provider_debug_id: error.debug_id)
        end
      end
    end
  end

  def record_batch_id(attempt, batch_id, provider_status, mismatched: false)
    attempt.with_lock do
      return unless attempt.active?
      if mismatched || (attempt.provider_batch_id && attempt.provider_batch_id != batch_id)
        attempt.update!(failure_code: "SUBMISSION_MISMATCH")
        return
      end

      attempt.update!(provider_batch_id: batch_id, provider_status: attempt.provider_status || provider_status, failure_code: nil)
    end
    PaypalPayoutSyncJob.perform_later(attempt_id: attempt.id)
  end
end

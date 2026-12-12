class PaypalRefundJob < ApplicationJob
  self.enqueue_after_transaction_commit = true
  retry_on PaypalClient::Error, wait: :polynomially_longer, attempts: 4

  def perform(id)
    refund = CampsiteSignupPaymentRefund.paypal_source.pending.find_by(id: id)
    return unless refund
    payment = refund.campsite_signup_payment
    return unless payment.paypal_source? && payment.paypal_environment == PaypalClient.environment &&
      Rails.env.production? == (payment.paypal_environment == "live")

    client = PaypalCheckoutClient.new
    if refund.paypal_refund_id
      result = client.refund_details(refund.paypal_refund_id)
    else
      return unless claim(refund)
      result = client.refund(refund)
    end
    apply_result(payment, refund, result, client)
  rescue PaypalClient::Error => error
    raise if error.retryable? || refund.paypal_refund_id

    # A later rejection does not rule out success of an earlier timed-out submission.
    refund.with_lock do
      if refund.pending? && !refund.paypal_refund_id && refund.failure_reason.nil?
        refund.update!(status: "failed", failure_reason: error.code)
      end
    end
  end

  private

  def claim(refund)
    refund.with_lock do
      return false unless refund.pending? && !refund.paypal_refund_id
      if refund.paypal_submitted_at
        return false if refund.updated_at > 1.minute.ago
        if refund.paypal_submitted_at < 5.hours.ago
          Rails.logger.error("PayPal refund #{refund.id} needs manual reconciliation")
          return false
        end
        refund.update!(failure_reason: "Awaiting confirmation of the original PayPal refund.")
        refund.touch
      else
        refund.update!(paypal_submitted_at: Time.current)
      end
      true
    end
  end

  def apply_result(payment, refund, result, client)
    id = result["id"]
    raise PaypalClient::Error unless id.is_a?(String) && PaypalClient::PROVIDER_ID.match?(id)

    payment.with_lock do
      refund.lock!
      return unless refund.pending?
      return if refund.paypal_refund_id && refund.paypal_refund_id != id
      return if result["invoice_id"].present? && result["invoice_id"] != refund.paypal_request_id

      refund.update!(paypal_refund_id: id)
      case result["status"]
      when "COMPLETED"
        return unless result["amount"] == client.money(refund).stringify_keys
        refund.update!(status: "succeeded", refunded_at: Time.current, failure_reason: nil)
        payment.increment!(:refunded_amount_cents, refund.amount_cents)
        payment.complete_refund!
      when "FAILED", "DENIED", "CANCELLED", "CANCELED"
        refund.update!(status: "failed", failure_reason: result["status"])
      end
    end
  end
end

class PaypalRefundCreator
  def initialize(payment:, amount_cents:, reason:, initiated_by: "system", refunded_by: nil, refund_type: "automatic")
    @payment = payment
    @attributes = { amount_cents: amount_cents, reason: reason, initiated_by: initiated_by,
      refunded_by: refunded_by, refund_type: refund_type }
  end

  def call
    @payment.with_lock do
      refund = @payment.refunds.build(@attributes.merge(source: "paypal", currency: @payment.currency,
        paypal_request_id: SecureRandom.uuid, status: "pending"))
      unless @payment.paypal_source? && @payment.refundable? && @payment.paypal_capture_id.present? &&
          refund.amount_cents.between?(1, @payment.remaining_refundable_amount_cents)
        refund.assign_attributes(status: "failed", failure_reason: "Check the PayPal capture and remaining refundable balance.")
        return refund
      end

      refund.save!
      PaypalRefundJob.perform_later(refund.id)
      refund
    end
  end
end

class PaypalCheckoutReconciliationJob < ApplicationJob
  def perform
    CampsiteSignupPayment.paypal_source.pending.where(paypal_environment: PaypalClient.environment)
      .where("paypal_order_id IS NOT NULL OR expires_at <= ? OR checkout_expires_at <= ?", Time.current, Time.current)
      .find_each { |payment| PaypalCheckoutSyncJob.perform_later(payment.id) }
    CampsiteSignupPaymentRefund.paypal_source.pending.find_each { |refund| PaypalRefundJob.perform_later(refund.id) }
  end
end

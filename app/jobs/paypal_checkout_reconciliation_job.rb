class PaypalCheckoutReconciliationJob < ApplicationJob
  before_enqueue { throw :abort unless reconciliation_enabled? }

  def perform
    return unless reconciliation_enabled?

    CampsiteSignupPayment.paypal_source.pending.where(paypal_environment: PaypalClient.environment)
      .where("paypal_order_id IS NOT NULL OR expires_at <= ? OR checkout_expires_at <= ?", Time.current, Time.current)
      .find_each { |payment| PaypalCheckoutSyncJob.perform_later(payment.id) }
    CampsiteSignupPaymentRefund.paypal_source.pending.find_each { |refund| PaypalRefundJob.perform_later(refund.id) }
  end

  private

  def reconciliation_enabled?
    PaymentProvider.paypal_checkout_flag_enabled? &&
      (SiteSetting.current.payment_provider == "paypal" || User.exists?(payment_provider: "paypal"))
  end
end

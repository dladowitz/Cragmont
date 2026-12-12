class PaypalCheckoutSyncJob < ApplicationJob
  retry_on PaypalClient::Error, PaypalCheckout::Unavailable, wait: :polynomially_longer, attempts: 4

  def perform(payment_id)
    payment = CampsiteSignupPayment.paypal_source.pending.find_by(id: payment_id)
    PaypalCheckout.new(payment).sync! if payment
  end
end

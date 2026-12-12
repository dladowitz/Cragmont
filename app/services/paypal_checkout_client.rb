class PaypalCheckoutClient < PaypalClient
  def self.advanced_cards?
    ENV["PAYPAL_ADVANCED_CARDS_ENABLED"] == "true"
  end

  def create_order(payment, return_url:, cancel_url:)
    context = { user_action: "PAY_NOW", shipping_preference: "NO_SHIPPING", return_url: return_url, cancel_url: cancel_url }
    payload = {
      intent: "CAPTURE",
      purchase_units: [ { custom_id: payment.paypal_request_id, amount: money(payment),
        description: "#{payment.campsite_signup.trip.name} campsite signup".truncate(127) } ]
    }
    if payment.checkout_card_mode == "advanced" || payment.paypal_venmo_enabled?
      # Leave the funding source open for Card Fields or Venmo approval.
      payload[:application_context] = context
    else
      payload[:payment_source] = { paypal: { experience_context: context } }
    end
    request(Net::HTTP::Post, "/v2/checkout/orders", request_id: "order-#{payment.paypal_request_id}", payload: payload)
  end

  def order(id)
    request(Net::HTTP::Get, "/v2/checkout/orders/#{checked_id(id)}")
  end

  def capture(payment)
    request(Net::HTTP::Post, "/v2/checkout/orders/#{checked_id(payment.paypal_order_id)}/capture",
      request_id: "capture-#{payment.paypal_request_id}", payload: {})
  end

  def capture_details(id)
    request(Net::HTTP::Get, "/v2/payments/captures/#{checked_id(id)}")
  end

  def refund(record)
    capture_id = record.campsite_signup_payment.paypal_capture_id
    request(Net::HTTP::Post, "/v2/payments/captures/#{checked_id(capture_id)}/refund",
      request_id: record.paypal_request_id, payload: { amount: money(record), invoice_id: record.paypal_request_id })
  end

  def refund_details(id)
    request(Net::HTTP::Get, "/v2/payments/refunds/#{checked_id(id)}")
  end

  def money(record)
    { currency_code: record.currency.upcase, value: format("%d.%02d", *record.amount_cents.divmod(100)) }
  end

  private

  def transmit(request)
    request["Prefer"] = "return=representation" if request.path.start_with?("/v2/")
    super
  end
end

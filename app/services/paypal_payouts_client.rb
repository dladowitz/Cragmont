class PaypalPayoutsClient < PaypalClient
  VENMO_SANDBOX_MESSAGE = "Venmo payouts are not supported in Sandbox mode. Use a PayPal account instead"
  PHONE_SANDBOX_MESSAGE = "Phone payouts are not supported in Sandbox mode. Use an email address instead"
  SANDBOX_ERRORS = {
    "SANDBOX_VENMO_UNAVAILABLE" => VENMO_SANDBOX_MESSAGE,
    "SANDBOX_PHONE_UNAVAILABLE" => PHONE_SANDBOX_MESSAGE
  }.freeze

  def self.payouts_flag_enabled?
    ENV["PAYPAL_PAYOUTS_ENABLED"] == "true"
  end

  def self.sending_enabled?
    configured? && (Rails.env.production? == (environment == "live")) &&
      payouts_flag_enabled? && ENV["PAYPAL_WEBHOOK_ID"].present?
  end

  def self.sandbox_warning(wallet, recipient_type, environment: self.environment)
    return unless environment == "sandbox"
    return VENMO_SANDBOX_MESSAGE if wallet == "venmo"

    PHONE_SANDBOX_MESSAGE if wallet == "paypal" && recipient_type == "PHONE"
  end

  def create_payout(attempt)
    raise Error.new(code: "MANUAL_PAYMENT_ONLY") if attempt.recipient_type == "PAYPAL_ME"

    label = attempt.club_expense? ? "Cragmont club expense reimbursement" : "Cragmont campsite reimbursement"
    item = {
      recipient_type: attempt.recipient_type,
      recipient_wallet: PayoutDestination::WALLETS.fetch(attempt.method),
      receiver: attempt.recipient_type == "USER_HANDLE" ? PayoutDestination.bare_handle(attempt.destination_identifier) : attempt.destination_identifier,
      amount: { currency: attempt.currency, value: format("%d.%02d", *attempt.amount_cents.divmod(100)) },
      sender_item_id: attempt.sender_item_id,
      purpose: "NON_GOODS_OR_SERVICES",
      note: label
    }
    item[:application_context] = { social_feed_privacy: "PRIVATE" } if attempt.method == "venmo"
    request(Net::HTTP::Post, "/v1/payments/payouts", payload: {
      sender_batch_header: { sender_batch_id: attempt.sender_batch_id, email_subject: label },
      items: [ item ]
    }, request_id: attempt.request_id)
  end

  def payout_batch(id)
    request(Net::HTTP::Get, "/v1/payments/payouts/#{checked_id(id)}")
  end

  def payout_item(id)
    request(Net::HTTP::Get, "/v1/payments/payouts-item/#{checked_id(id)}")
  end
end

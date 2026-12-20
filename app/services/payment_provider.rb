module PaymentProvider
  LABELS = { "stripe" => "Stripe", "paypal" => "PayPal" }.freeze
  CARD_MODES = {
    "guest" => "Standard cards",
    "advanced" => "Advanced cards"
  }.freeze

  def self.default_card_mode
    PaypalCheckoutClient.advanced_cards? ? "advanced" : "guest"
  end

  def self.card_mode(user, settings)
    paypal_settings(user, settings).paypal_card_mode || default_card_mode
  end

  def self.wallet_enabled?(user, settings)
    config = paypal_settings(user, settings)
    config.paypal_card_mode == "wallet" || config.paypal_wallet_enabled?
  end

  def self.paypal_settings(user, settings)
    user&.payment_provider == "paypal" && user.paypal_card_mode.present? ? user : settings
  end

  def self.paypal_checkout_flag_enabled?
    ENV["PAYPAL_CHECKOUT_ENABLED"] == "true"
  end

  def self.paypal_selection
    return :club if SiteSetting.current.payment_provider == "paypal"
    :individual if User.exists?(payment_provider: "paypal")
  end

  def self.paypal_enabled?
    paypal_checkout_flag_enabled? && PaypalCheckoutClient.configured? &&
      (Rails.env.production? == (PaypalCheckoutClient.environment == "live")) && ENV["PAYPAL_WEBHOOK_ID"].present?
  end

  def self.for(user, default: SiteSetting.current.payment_provider)
    (user&.payment_provider || default) == "paypal" && paypal_enabled? ? "paypal" : "stripe"
  end
end

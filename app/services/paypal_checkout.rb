class PaypalCheckout
  class Unavailable < StandardError; end

  def initialize(payment, client: PaypalCheckoutClient.new)
    @payment = payment
    @client = client
  end

  def start!(return_url:, cancel_url:)
    check_environment!
    request_id = payment.with_lock do
      return payment unless payment.pending?
      return payment if payment.paypal_capture_started_at || payment.checkout_active?
      if payment.payment_link_expired?
        CampsiteSignupPaymentLifecycle.expire_checkout!(payment: payment)
        return payment
      end

      # Concurrent starts share one order request until its approval window closes.
      if payment.paypal_request_id && !payment.paypal_order_id && payment.checkout_expires_at&.future?
        payment.update!(paypal_item_description: order_description) if payment.paypal_item_description.nil?
        next payment.paypal_request_id
      end
      payment.update!(paypal_request_id: SecureRandom.uuid, paypal_order_id: nil,
        paypal_item_description: order_description,
        checkout_url: nil, checkout_expires_at: [ payment.expires_at, 30.minutes.from_now ].compact.min)
      payment.paypal_request_id
    end
    order = client.create_order(payment, return_url: return_url, cancel_url: cancel_url)
    link = Array(order["links"]).find { |item| item.is_a?(Hash) && item["rel"].in?(%w[payer-action approve]) }
    raise Unavailable unless order["id"].is_a?(String) && PaypalClient::PROVIDER_ID.match?(order["id"]) &&
      payment.verified_checkout_url(link&.fetch("href", nil))

    payment.with_lock do
      return payment unless payment.pending? && payment.paypal_request_id == request_id

      payment.update!(paypal_order_id: order["id"], checkout_url: link["href"])
    end
    if Rails.env.development? && payment.checkout_expires_at
      PaypalCheckoutSyncJob.set(wait_until: payment.checkout_expires_at).perform_later(payment.id)
    end
    payment
  rescue PaypalClient::Error, Unavailable => error
    Rails.logger.warn("PayPal checkout unavailable payment=#{payment.id} error=#{error.class}")
    payment.with_lock do
      if payment.pending? && payment.paypal_request_id == request_id && !payment.paypal_order_id
        CampsiteSignupPaymentLifecycle.expire_checkout!(payment: payment)
      end
    end
    raise Unavailable, "PayPal checkout is unavailable. Please try again."
  end

  def sync!
    check_environment!
    return unless payment.pending?
    order_id = payment.paypal_order_id
    return expire!(order_id) if expired_without_capture?
    return if order_id.blank?
    if payment.paypal_capture_id
      return apply_capture!(client.capture_details(payment.paypal_capture_id), order_id)
    end

    order = client.order(order_id)
    unit = verified_unit(order, order_id)
    if order["status"] == "APPROVED" && unit.dig("payments", "captures").blank?
      return unless allowed_source?(order["payment_source"])
      return unless begin_capture!(order_id)

      begin
        client.capture(payment)
      rescue PaypalClient::Error => error
        raise unless error.code.in?(%w[INSTRUMENT_DECLINED PAYER_CANNOT_PAY TRANSACTION_REFUSED])

        return decline!(order_id)
      end
      order = client.order(order_id)
      unit = verified_unit(order, order_id)
    end
    capture = unit.dig("payments", "captures")&.first
    if capture
      apply_capture!(capture, order_id)
    elsif order["status"] == "VOIDED"
      decline!(order_id)
    end
  rescue PaypalClient::Error => error
    raise unless error.http_status == 404 && !payment.paypal_capture_started_at

    expire!(order_id)
  end

  private

  attr_reader :payment, :client

  def order_description
    signup = payment.campsite_signup
    suffix = " — Campsite signup"
    if signup.arrival_date && signup.checkout_date
      suffix += " (#{signup.arrival_date.strftime('%b %-d, %Y')} to #{signup.checkout_date.strftime('%b %-d, %Y')})"
    end
    signup.trip.name.truncate(127 - suffix.length) + suffix
  end

  def allowed_source?(source)
    if source.is_a?(Hash) && source.key?("venmo")
      return payment.paypal_venmo_enabled? && source["venmo"].is_a?(Hash)
    end
    return true unless payment.checkout_card_mode == "advanced"
    return false unless source.is_a?(Hash)

    (PaypalCheckoutClient.advanced_cards? && source["card"].is_a?(Hash)) ||
      (payment.paypal_wallet_enabled? && source["paypal"].is_a?(Hash))
  end

  def check_environment!
    raise Unavailable unless payment.paypal_source? && payment.paypal_environment == PaypalClient.environment &&
      Rails.env.production? == (payment.paypal_environment == "live")
  end

  def verified_unit(order, order_id)
    units = order["purchase_units"]
    raise Unavailable unless order["id"] == order_id && units.is_a?(Array) && units.size == 1 &&
      units.first["custom_id"] == payment.paypal_request_id && matches_amount?(units.first["amount"])

    units.first
  end

  def matches_amount?(amount)
    amount.is_a?(Hash) && amount.slice("value", "currency_code") == client.money(payment).stringify_keys
  end

  def expired_without_capture?
    !payment.paypal_capture_started_at && (payment.payment_link_expired? || payment.checkout_expires_at&.past?)
  end

  def expire!(order_id)
    payment.with_lock do
      return if payment.paypal_order_id != order_id || payment.paypal_capture_started_at
      CampsiteSignupPaymentLifecycle.expire_checkout!(payment: payment)
    end
  end

  # Commit the capture intent before the network call. Never replace this order on a timeout.
  def begin_capture!(order_id)
    payment.with_lock do
      return false unless payment.pending? && payment.paypal_order_id == order_id
      return false if expired_without_capture? || payment.paypal_capture_id
      if payment.paypal_capture_started_at
        return false if payment.updated_at > 1.minute.ago
        # Poll uncertain orders, but stop re-submitting after the retry window.
        return false if payment.paypal_capture_started_at < 5.hours.ago
      end

      signup = payment.campsite_signup.reload
      return false unless (signup.pending_payment? || signup.confirmed?) && signup.current_payment == payment

      if payment.paypal_capture_started_at
        payment.touch
      else
        payment.update!(paypal_capture_started_at: Time.current, checkout_url: nil)
      end
    end
  end

  def decline!(order_id)
    payment.with_lock do
      return unless payment.pending? && payment.paypal_order_id == order_id

      payment.update!(checkout_expires_at: payment.expires_at, paypal_capture_started_at: nil)
      CampsiteSignupPaymentLifecycle.expire_checkout!(payment: payment)
    end
  end

  def apply_capture!(capture, order_id)
    raise Unavailable unless capture.is_a?(Hash) && matches_amount?(capture["amount"]) && capture["id"].is_a?(String) &&
      PaypalClient::PROVIDER_ID.match?(capture["id"])

    payment.with_lock do
      return unless payment.pending? && payment.paypal_order_id == order_id
      raise Unavailable if payment.paypal_capture_id && payment.paypal_capture_id != capture["id"]

      payment.update!(paypal_capture_id: capture["id"], paypal_capture_started_at: payment.paypal_capture_started_at || Time.current,
        checkout_url: nil)
      case capture["status"]
      when "COMPLETED"
        fee = capture.dig("seller_receivable_breakdown", "paypal_fee")
        if fee && fee["currency_code"] == payment.currency.upcase
          payment.update!(paypal_processing_fee_cents: (BigDecimal(fee.fetch("value")) * 100).round)
        end
        CampsiteSignupPaymentLifecycle.fulfill_checkout!(payment: payment)
      when "DECLINED", "DENIED", "FAILED"
        decline!(order_id)
      end
    end
  end
end

class CampsiteRepayment
  class VerificationError < StandardError; end

  def initialize(cancellation)
    @record = cancellation
  end

  # Only release a Checkout URL once its session and exact amount have committed.
  # Serialize edits, payment returns and webhooks on the same cancellation.
  def checkout!(amount, return_url)
    @record.with_lock do
      next if @record.settled?
      raise CampsiteCancellation::Unavailable, "No repayment is due." unless @record.reimbursed?
      raise CampsiteCancellation::Unavailable, "Please contact Finance about the original reimbursement." if @record.payout_reversed?
      cents = parse_amount(amount)
      session = reconcile!
      next if @record.paid_at?

      if session && @record.checkout_cents != cents
        expire!(session)
        session = nil
      end
      session ||= create!(cents, return_url)
      checkout_url(session)
    end
  end

  def confirm!(no_refund: false)
    @record.with_lock do
      next if @record.settled?

      if no_refund && @record.reimbursed?
        session = reconcile!
        next if @record.paid_at?
        expire!(session) if session
        @record.no_refund_reported_at ||= Time.current
      end
      @record.confirmed_at ||= Time.current
      @record.save!
    end
  end

  def verify!(session_id)
    @record.with_lock do
      next if @record.settled? || session_id.blank? || @record.stripe_session_id != session_id

      reconcile!
    end
  end

  private

  def sessions
    @sessions ||= Rails.application.config.x.campsite_checkout_sessions.presence || begin
      key = ENV["STRIPE_SECRET_KEY"].presence
      raise VerificationError unless key

      # Use the bundled SDK's card allowlist without changing shared Stripe settings.
      Stripe::StripeClient.new(key, stripe_version: Stripe::ApiVersion::CURRENT).v1.checkout.sessions
    end
  end

  def parse_amount(value)
    if value.is_a?(String) && value.match?(/\A\d{1,8}(?:\.\d{1,2})?\z/)
      cents = (BigDecimal(value) * 100).to_i
      return cents if cents.between?(50, @record.reimbursed_cents)
    end
    raise CampsiteCancellation::Unavailable, "Enter at least $0.50, up to the amount reimbursed, with at most two decimal places."
  end

  def create!(cents, return_url)
    metadata = { campsite_cancellation_id: @record.id.to_s }
    params = {
      mode: "payment", allowed_payment_method_types: [ "card" ], adaptive_pricing: { enabled: false },
      metadata: metadata, payment_intent_data: { metadata: metadata },
      success_url: return_url, cancel_url: return_url,
      line_items: [ { quantity: 1, price_data: {
        currency: "usd", unit_amount: cents, product_data: { name: "Cragmont campsite refund return" }
      } } ]
    }
    key = "campsite-return-#{@record.id}-#{@record.checkout_version}-#{Digest::SHA256.hexdigest(params.to_json)}"
    session = sessions.create(params, idempotency_key: key)
    raise VerificationError unless session[:id].present? && session[:status] == "open"
    check_details!(session, cents)
    @record.update!(stripe_session_id: session.id, checkout_cents: cents, confirmed_at: @record.confirmed_at || Time.current,
      no_refund_reported_at: nil)
    session
  end

  def checkout_url(session)
    uri = URI.parse(session[:url].to_s)
    raise VerificationError unless uri.is_a?(URI::HTTPS) && uri.host == "checkout.stripe.com" && !uri.userinfo && uri.port == 443

    uri.to_s
  rescue URI::InvalidURIError
    raise VerificationError
  end

  def check_details!(session, cents)
    raise VerificationError unless session[:mode] == "payment" && session[:currency] == "usd" &&
      session[:allowed_payment_method_types] == [ "card" ] && session[:amount_total] == cents &&
      session[:metadata]&.[]("campsite_cancellation_id") == @record.id.to_s
  end

  # Never trust a return parameter, webhook body or local expiration clock as proof.
  def reconcile!
    return unless @record.stripe_session_id?

    session = sessions.retrieve(@record.stripe_session_id)
    raise VerificationError unless session[:id] == @record.stripe_session_id
    check_details!(session, @record.checkout_cents)
    case session[:status]
    when "open"
      raise VerificationError unless session[:payment_status] == "unpaid"
      return session
    when "expired"
      clear_expired!(session)
    when "complete"
      raise VerificationError unless session[:payment_status] == "paid" && session[:payment_intent].is_a?(String) &&
        session[:payment_intent].present?

      @record.update!(stripe_payment_intent_id: session[:payment_intent], returned_cents: session[:amount_total], paid_at: Time.current)
    else
      raise VerificationError
    end
    nil
  end

  def expire!(session)
    clear_expired!(sessions.expire(session.id))
  end

  def clear_expired!(session)
    raise VerificationError unless session[:id] == @record.stripe_session_id && session[:status] == "expired" &&
      session[:payment_status] == "unpaid"

    @record.update!(stripe_session_id: nil, checkout_version: @record.checkout_version + 1)
  end
end

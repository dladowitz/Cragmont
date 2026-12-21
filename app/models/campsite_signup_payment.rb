class CampsiteSignupPayment < ApplicationRecord
  SOURCES = %w[stripe paypal manual waived].freeze
  STATUSES = %w[pending paid expired refunded partially_refunded waived failed].freeze

  belongs_to :campsite_signup
  belongs_to :created_by, -> { with_deleted }, class_name: "User", optional: true
  has_many :refunds,
    class_name: "CampsiteSignupPaymentRefund",
    dependent: :destroy,
    inverse_of: :campsite_signup_payment

  enum :source, SOURCES.index_with(&:itself), suffix: true
  enum :status, STATUSES.index_with(&:itself)

  validates :source, presence: true, inclusion: { in: SOURCES }
  validates :status, presence: true, inclusion: { in: STATUSES }
  validates :amount_cents, :refunded_amount_cents,
    numericality: { only_integer: true, greater_than_or_equal_to: 0 }
  validates :stripe_processing_fee_cents, :paypal_processing_fee_cents,
    numericality: { only_integer: true, greater_than_or_equal_to: 0 },
    allow_nil: true
  validates :currency, presence: true
  validates :waived_reason, presence: true, if: :waived?
  validates :manual_payment_method, presence: true, if: :manual_source?
  validate :refunded_amount_not_more_than_amount

  scope :current_first, -> { order(created_at: :desc, id: :desc) }
  scope :completed_for_transactions, -> { where(status: %w[paid waived refunded partially_refunded]) }

  def remaining_refundable_amount_cents
    reserved = paypal_source? ? refunds.pending.sum(:amount_cents) : 0
    [ amount_cents - refunded_amount_cents - reserved, 0 ].max
  end

  def online?
    stripe_source? || paypal_source?
  end

  def provider_label
    PaymentProvider::LABELS.fetch(source) { source.titleize }
  end

  def processing_fee_cents
    paypal_source? ? paypal_processing_fee_cents : stripe_processing_fee_cents
  end

  def checkout_card_mode
    paypal_card_mode || PaymentProvider.default_card_mode
  end

  def net_amount_cents
    amount_cents - refunded_amount_cents - processing_fee_cents if processing_fee_cents
  end

  def verified_checkout_url(url = checkout_url)
    return unless online?
    host = if paypal_source?
      return unless paypal_environment == PaypalClient.environment
      paypal_environment == "live" ? "www.paypal.com" : "www.sandbox.paypal.com"
    else
      "checkout.stripe.com"
    end
    uri = URI.parse(url.to_s)
    uri.to_s if uri.is_a?(URI::HTTPS) && uri.host == host && !uri.userinfo && uri.port == 443
  rescue URI::InvalidURIError
    nil
  end

  def stripe_net_amount_cents
    net_amount_cents if stripe_source?
  end

  def refundable?
    paid? || partially_refunded?
  end

  def checkout_active?
    checkout_url.present? && checkout_expires_at.present? && checkout_expires_at.future?
  end

  def payment_link_expired?
    expires_at.present? && expires_at.past?
  end

  def long_lived_payment_link?
    expires_at.present? && checkout_expires_at.present? && expires_at > checkout_expires_at
  end

  def complete_refund!
    if refunded_amount_cents == amount_cents
      update!(status: "refunded")
    elsif refunded_amount_cents.positive?
      update!(status: "partially_refunded")
    end
  end

  private

  def refunded_amount_not_more_than_amount
    return if amount_cents.blank? || refunded_amount_cents.blank?
    return if refunded_amount_cents <= amount_cents

    errors.add(:refunded_amount_cents, "cannot exceed amount")
  end
end

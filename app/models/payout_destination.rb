class PayoutDestination < ApplicationRecord
  WALLETS = { "venmo" => "Venmo", "paypal" => "PayPal" }.freeze
  VENMO_RECIPIENT_TYPES = { "USER_HANDLE" => "Handle", "EMAIL" => "Email address", "PHONE" => "US mobile number" }.freeze
  VENMO_HANDLE = /\A@?[A-Za-z0-9_-]{1,63}\z/
  US_PHONE = /\A(?:\+?1[ .-]?)?(?:\([2-9]\d{2}\)|[2-9]\d{2})[ .-]?[2-9]\d{2}[ .-]?\d{4}\z/

  belongs_to :user
  encrypts :identifier, key_provider: PayoutIdentifierEncryption
  attr_accessor :consent

  normalizes :identifier, with: ->(value) { value.strip }
  normalizes :venmo_recipient_type, with: ->(value) { value.presence unless value == "USER_HANDLE" }
  before_validation :normalize_destination
  validates :wallet, inclusion: { in: WALLETS.keys, message: "Choose Venmo or PayPal." }
  validates :confirmed_at, presence: true
  validates :venmo_recipient_type, inclusion: { in: VENMO_RECIPIENT_TYPES.keys, message: "Choose how to send to Venmo." }, allow_nil: true
  validate :identifier_matches_recipient_type

  def self.recipient_type(wallet, venmo_recipient_type)
    wallet == "venmo" ? (venmo_recipient_type || "USER_HANDLE") : "EMAIL"
  end

  def self.normalize_us_phone(value)
    return unless US_PHONE.match?(value)

    "+1#{value.delete('^0-9').last(10)}"
  end

  def self.mask(identifier, wallet, venmo_recipient_type = nil)
    return if identifier.blank?

    case recipient_type(wallet, venmo_recipient_type)
    when "USER_HANDLE"
      handle = identifier.delete_prefix("@")
      "@•••#{handle.last([ handle.length - 1, 3 ].min)}"
    when "PHONE"
      "•••-•••-#{identifier.last(4)}"
    else
      "#{identifier.first}•••@•••"
    end
  end

  def masked_identifier
    self.class.mask(identifier, wallet, venmo_recipient_type)
  end

  def recipient_type
    self.class.recipient_type(wallet, venmo_recipient_type)
  end

  def payout_details_changed?
    will_save_change_to_wallet? || will_save_change_to_identifier? ||
      (wallet == "venmo" && will_save_change_to_venmo_recipient_type?)
  end

  private

  def normalize_destination
    self.venmo_recipient_type = nil unless wallet == "venmo"
    self.identifier = self.class.normalize_us_phone(identifier) || identifier if recipient_type == "PHONE"
  end

  def identifier_matches_recipient_type
    return unless WALLETS.key?(wallet)

    case recipient_type
    when "USER_HANDLE"
      pattern = VENMO_HANDLE
      message = "Enter a Venmo handle, like @ahonnold or ahonnold."
    when "EMAIL"
      pattern = URI::MailTo::EMAIL_REGEXP
      message = wallet == "venmo" ? "Enter the email address for your Venmo account." : "Enter the email address for your PayPal account."
    when "PHONE"
      pattern = US_PHONE
      message = "Enter a US mobile number, like (415) 555-0123."
    else
      return
    end
    return if identifier.present? && identifier.ascii_only? && identifier.bytesize <= 127 && pattern.match?(identifier)

    errors.add(:identifier, message)
  end
end

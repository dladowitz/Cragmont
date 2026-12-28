class PayoutDestination < ApplicationRecord
  WALLETS = { "venmo" => "Venmo", "paypal" => "PayPal" }.freeze
  RECIPIENT_TYPES = {
    "venmo" => { "USER_HANDLE" => "Handle", "EMAIL" => "Email address", "PHONE" => "US mobile number" }.freeze,
    "paypal" => { "PAYPAL_ME" => "PayPal.Me handle", "EMAIL" => "Email address", "PHONE" => "Phone number" }.freeze
  }.freeze
  PAYPAL_EMAIL_SUFFIX = /\.(?:[a-z]{2,63}|xn--[a-z0-9-]{1,58}[a-z0-9])\z/i
  PAYPAL_ME_HANDLE = /\A(?![0-9]{7,15}\z)[A-Za-z0-9]{1,20}\z/
  VENMO_HANDLE = /\A[A-Za-z0-9_-]{1,63}\z/
  US_PHONE = /\A(?:\+?1[ .-]?)?(?:\([2-9]\d{2}\)|[2-9]\d{2})[ .-]?[2-9]\d{2}[ .-]?\d{4}\z/
  INTERNATIONAL_PHONE = /\A\+[1-9]\d{1,14}\z/
  PAYOUT_DETAILS = %w[wallet identifier venmo_recipient_type paypal_recipient_type].freeze

  belongs_to :user, -> { with_deleted }
  encrypts :identifier, key_provider: PayoutIdentifierEncryption
  attr_accessor :consent

  normalizes :identifier, with: ->(value) { value.strip }
  normalizes :venmo_recipient_type, with: ->(value) { value.presence unless value == "USER_HANDLE" }
  normalizes :paypal_recipient_type, with: ->(value) { value.presence unless value == "EMAIL" }
  before_validation :normalize_destination
  validates :wallet, inclusion: { in: WALLETS.keys, message: "Choose Venmo or PayPal." }
  validates :confirmed_at, presence: true
  validates :venmo_recipient_type, inclusion: { in: RECIPIENT_TYPES.fetch("venmo").keys, message: "Choose how to send to Venmo." }, allow_nil: true
  validates :paypal_recipient_type, inclusion: { in: RECIPIENT_TYPES.fetch("paypal").keys, message: "Choose how to send to PayPal." }, allow_nil: true
  validate :identifier_matches_recipient_type

  def self.recipient_type(wallet, venmo_recipient_type:, paypal_recipient_type:)
    wallet == "venmo" ? (venmo_recipient_type || "USER_HANDLE") : (paypal_recipient_type || "EMAIL")
  end

  def self.normalize_phone(value, wallet:)
    return "+1#{value.delete('^0-9').last(10)}" if US_PHONE.match?(value)
    return unless wallet == "paypal" && /\A\+[\d .()-]+\z/.match?(value)

    phone = value.delete(" .()-")
    phone if INTERNATIONAL_PHONE.match?(phone)
  end

  def self.mask(identifier, type)
    return if identifier.blank?

    case type
    when "USER_HANDLE", "PAYPAL_ME"
      handle = identifier.delete_prefix("@")
      "@•••#{handle.last([ handle.length - 1, 3 ].min)}"
    when "PHONE"
      "•••-•••-#{identifier.last(4)}"
    when "PAYPAL_ID"
      "•••#{identifier.last(4)}"
    else
      "#{identifier.first}•••@•••"
    end
  end

  def masked_identifier
    self.class.mask(identifier, recipient_type)
  end

  def recipient_type
    self.class.recipient_type(wallet, venmo_recipient_type:, paypal_recipient_type:)
  end

  def recipient_type_supported?
    RECIPIENT_TYPES.fetch(wallet, {}).key?(recipient_type)
  end

  def paypal_me?
    wallet == "paypal" && recipient_type == "PAYPAL_ME"
  end

  def automated_payout_supported?
    recipient_type_supported? && !paypal_me?
  end

  # Member forms can opt into PayPal contacts. Older forms default to a handle.
  def assign_account(attributes, paypal_contacts: false)
    assign_attributes(attributes.slice(:wallet, :venmo_recipient_type))
    self.identifier = attributes[:identifier]
    return unless wallet == "paypal"

    type = attributes[:paypal_recipient_type].presence || "PAYPAL_ME"
    if type == "PAYPAL_ME" || (paypal_contacts && RECIPIENT_TYPES.fetch("paypal").key?(type))
      self.paypal_recipient_type = type
    else
      self.paypal_recipient_type = "PAYPAL_ME"
      self.identifier = nil
      errors.add(:identifier, "Enter a PayPal handle to save a PayPal account.")
    end
  end

  def identifier_for_payout
    recipient_type == "USER_HANDLE" ? identifier.delete_prefix("@") : identifier
  end

  def payout_details_changed?
    changes_to_save.keys.intersect?(PAYOUT_DETAILS)
  end

  def saved_change_to_payout_details?
    saved_changes.keys.intersect?(PAYOUT_DETAILS)
  end

  # Snapshot the saved settings so queued emails survive later edits and removals.
  def notification_settings
    { wallet: wallet, recipient_type: recipient_type, ciphertext: ciphertext_for(:identifier) }
  end

  private

  def normalize_destination
    self.venmo_recipient_type = nil unless wallet == "venmo"
    self.paypal_recipient_type = nil unless wallet == "paypal"
    self.identifier = self.class.normalize_phone(identifier, wallet:) || identifier if recipient_type == "PHONE"
  end

  def identifier_matches_recipient_type
    return unless WALLETS.key?(wallet)

    case recipient_type
    when "PAYPAL_ME"
      pattern = PAYPAL_ME_HANDLE
      message = "Enter your PayPal handle using up to 20 letters and numbers. Omit the link, email address or phone number."
    when "USER_HANDLE"
      pattern = VENMO_HANDLE
      message = "Enter your Venmo handle without the @ symbol, like ahonnold."
    when "EMAIL"
      if wallet == "paypal" && !PAYPAL_EMAIL_SUFFIX.match?(identifier.to_s)
        errors.add(:identifier, "Enter a complete PayPal email address, like name@example.com.")
        return
      end
      pattern = URI::MailTo::EMAIL_REGEXP
      message = wallet == "venmo" ? "Enter the email address for your Venmo account." : "Enter the email address for your PayPal account."
    when "PHONE"
      pattern = wallet == "venmo" ? US_PHONE : INTERNATIONAL_PHONE
      message = wallet == "venmo" ? "Enter a US mobile number, like (415) 555-0123." :
        "Enter a phone number from your PayPal account. Include the country code for numbers outside the US."
    else
      return
    end
    return if identifier.present? && identifier.ascii_only? && identifier.bytesize <= 127 && pattern.match?(identifier)

    errors.add(:identifier, message)
  end
end

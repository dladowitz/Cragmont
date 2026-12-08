class PayoutDestination < ApplicationRecord
  WALLETS = { "venmo" => "Venmo", "paypal" => "PayPal" }.freeze
  IDENTIFIERS = { "venmo" => /\A@[A-Za-z0-9_-]{1,63}\z/, "paypal" => URI::MailTo::EMAIL_REGEXP }.freeze

  belongs_to :user
  encrypts :identifier, key_provider: PayoutIdentifierEncryption
  attr_accessor :consent

  normalizes :identifier, with: ->(value) { value.strip }
  validates :wallet, inclusion: { in: WALLETS.keys }
  validates :confirmed_at, presence: true
  validate :identifier_matches_wallet

  def self.mask(identifier, wallet)
    return if identifier.blank?

    if wallet == "venmo"
      handle = identifier.delete_prefix("@")
      "@•••#{handle.last([ handle.length - 1, 3 ].min)}"
    else
      "#{identifier.first}•••@•••"
    end
  end

  def masked_identifier
    self.class.mask(identifier, wallet)
  end

  private

  def identifier_matches_wallet
    return if identifier.present? && identifier.ascii_only? && identifier.bytesize <= 127 &&
      IDENTIFIERS[wallet]&.match?(identifier)

    errors.add(:identifier, wallet == "venmo" ? "must be a Venmo handle starting with @" : "must be a valid PayPal email address")
  end
end

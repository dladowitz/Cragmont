class PayoutDestination < ApplicationRecord
  WALLETS = { "venmo" => "Venmo", "paypal" => "PayPal" }.freeze
  IDENTIFIERS = { "venmo" => /\A@[A-Za-z0-9_-]{1,63}\z/, "paypal" => URI::MailTo::EMAIL_REGEXP }.freeze

  belongs_to :user
  encrypts :identifier, key_provider: PayoutIdentifierEncryption
  attr_accessor :consent

  normalizes :identifier, with: ->(value) { value.strip }
  validates :wallet, inclusion: { in: WALLETS.keys, message: "Choose Venmo or PayPal." }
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
    pattern = IDENTIFIERS[wallet]
    return unless pattern
    return if identifier.present? && identifier.ascii_only? && identifier.bytesize <= 127 && pattern.match?(identifier)

    message = if wallet == "venmo"
      "Enter a Venmo handle starting with @, like @ahonnold."
    else
      "Enter the email address for your PayPal account."
    end
    errors.add(:identifier, message)
  end
end

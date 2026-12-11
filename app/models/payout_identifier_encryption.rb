module PayoutIdentifierEncryption
  def self.encryption_key
    provider.encryption_key
  end

  def self.decryption_keys(encrypted_message)
    provider.decryption_keys(encrypted_message)
  end

  def self.provider
    @provider ||= ActiveRecord::Encryption::KeyProvider.new(
      [ ActiveRecord::Encryption::Key.new(Rails.application.key_generator.generate_key("cragmont/payout-identifiers/v1", 32)) ]
    )
  end
end

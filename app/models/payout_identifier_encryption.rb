module PayoutIdentifierEncryption
  def self.encryption_key
    provider.encryption_key
  end

  def self.decryption_keys(encrypted_message)
    provider.decryption_keys(encrypted_message)
  end

  def self.provider
    @provider ||= begin
      local_key = Rails.application.key_generator.generate_key("cragmont/payout-identifiers/v1", 32)
      keys = [ ActiveRecord::Encryption::Key.new(local_key) ]
      if Rails.env.development? && (shared = ENV["DEVELOPMENT_PAYOUT_KEY_HEX"].presence)
        raise ArgumentError, "DEVELOPMENT_PAYOUT_KEY_HEX must be 64 hex digits" unless shared.match?(/\A[0-9a-f]{64}\z/i)

        # Rails writes with the last key and can still read this checkout's older records.
        keys << ActiveRecord::Encryption::Key.new([ shared ].pack("H*"))
      end
      ActiveRecord::Encryption::KeyProvider.new(keys)
    end
  end
end

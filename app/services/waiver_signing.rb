class WaiverSigning
  class InvalidReference < StandardError; end

  attr_reader :version, :reset_id, :year

  def initialize(user:, trip: nil, year: nil, reference: nil)
    @year = trip&.start_date&.year || year || Date.current.year
    @purpose = "waiver/#{user.id}/#{trip&.id || 'standalone'}/#{@year}"
    if reference.nil?
      @reset_id = WaiverReset.current_id
      @version = WaiverVersion.for_year(@year)
    else
      data = verifier.verified(reference.to_s, purpose: @purpose)
      raise InvalidReference unless data

      version_id, @reset_id = data
      @version = WaiverVersion.published.find_by(id: version_id)
      raise InvalidReference unless @version
    end
  end

  def reference
    verifier.generate([ version.id, reset_id ], purpose: @purpose, expires_in: 1.day)
  end

  def self.submitted(user:, trip:, year:, reference:)
    signing = new(user: user, trip: trip, year: year, reference: reference)
    # Forms opened before versioning only ever displayed the original document.
    if reference.nil? && (!signing.version.original? || signing.reset_id)
      raise InvalidReference
    end
    signing
  end

  private

  def verifier
    Rails.application.message_verifier(:waiver_signing)
  end
end

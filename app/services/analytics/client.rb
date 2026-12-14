require "googleauth"
require "net/http"

module Analytics
  class Client
    class Unavailable < StandardError; end

    def initialize(property: ENV["GOOGLE_ANALYTICS_PROPERTY_ID"])
      @property = property
    end

    def reports(requests)
      return unless @property&.match?(/\A\d+\z/)

      Rails.cache.fetch([ "ga4", @property, Digest::SHA256.hexdigest(requests.to_json) ], expires_in: 1.hour, skip_nil: true) do
        fetch_reports(requests)
      end
    end

    private

    def fetch_reports(requests)
      connection = Faraday.new(request: { open_timeout: 3, timeout: 5 })
      token = credentials.fetch_access_token!(connection: connection).fetch("access_token")
      uri = URI("https://analyticsdata.googleapis.com/v1beta/properties/#{@property}:batchRunReports")
      Net::HTTP.start(uri.host, uri.port, use_ssl: true, open_timeout: 3, read_timeout: 6) do |http|
        requests.each_slice(5).flat_map do |batch|
          response = http.post(uri.path, { requests: batch.map(&:last) }.to_json,
            "Authorization" => "Bearer #{token}", "Content-Type" => "application/json")
          raise Unavailable, response.code unless response.is_a?(Net::HTTPSuccess)

          reports = JSON.parse(response.body).fetch("reports")
          raise Unavailable unless reports.size == batch.size

          batch.map(&:first).zip(reports)
        end.to_h
      end
    rescue StandardError => error
      # Never log token exchange payloads, credentials or API response bodies.
      code = error.message if error.is_a?(Unavailable)
      Rails.logger.warn("Analytics unavailable (#{error.class} #{code})")
      nil
    end

    def credentials
      json = ENV["GOOGLE_ANALYTICS_KEY_JSON"].presence || File.read(ENV.fetch("GOOGLE_ANALYTICS_KEY_FILE"))
      Google::Auth::ServiceAccountCredentials.make_creds(
        json_key_io: StringIO.new(json), scope: "https://www.googleapis.com/auth/analytics.readonly"
      )
    end
  end
end

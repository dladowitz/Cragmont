require "net/http"

class ClubCalendarSync
  ORIGINAL_CALENDAR_ID = "r3tm7j4075q7a3kqjbqfke4e8c@group.calendar.google.com".freeze
  MARKER = "cragmontTripId".freeze
  OAUTH_KEYS = %w[CLUB_CALENDAR_CLIENT_ID CLUB_CALENDAR_CLIENT_SECRET CLUB_CALENDAR_REFRESH_TOKEN].freeze

  def self.calendar_id(environment: Rails.env, env: ENV)
    case environment.to_s
    when "production" then ORIGINAL_CALENDAR_ID
    when "staging"
      id = env["CLUB_CALENDAR_STAGING_ID"].to_s.strip
      id.presence unless id.casecmp?(ORIGINAL_CALENDAR_ID)
    end
  end

  def self.run
    id = calendar_id
    credentials = ENV.values_at(*OAUTH_KEYS)
    return if id.blank? || credentials.any?(&:blank?)

    new(api: GoogleApi.new(id, credentials)).run
  end

  def initialize(api:, now: Time.current, url_options: Rails.application.routes.default_url_options)
    @api = api
    @url_options = url_options
    @today = now.in_time_zone(TripCalendar::TIME_ZONE).to_date
  end

  def run
    midnight = @today.in_time_zone(TripCalendar::TIME_ZONE).iso8601
    events = @api.events_since(midnight).reject { |event| event["status"] == "cancelled" || event["start"].blank? }
    managed, manual = events.partition { |event| trip_id(event).present? }
    desired = Trip.visible_for_public.where("end_date >= ?", @today - 1).order(:id).select { |trip| current?(trip) }.index_by { |trip| trip.id.to_s }
    existing = managed.index_by { |event| trip_id(event) }

    desired.each do |id, trip|
      payload = event_payload(trip)
      if (event = existing[id])
        @api.update(event, payload) unless matches?(event, payload)
      elsif manual.none? { |event| duplicate?(event, payload) }
        @api.insert(payload)
      end
    end

    managed.each { |event| @api.remove(event) unless desired.key?(trip_id(event)) }
  end

  private

  def current?(trip)
    return true if trip.end_date >= @today

    _, end_time = TripCalendar.timed_range(trip)
    end_time && end_time.to_date >= @today
  end

  def trip_id(event)
    event.dig("extendedProperties", "private", MARKER)
  end

  def event_payload(trip)
    privacy = MemberLinkPrivacy.new(urls: [ trip.whatsapp_group, trip.photo_album_url ])
    start_time, end_time = TripCalendar.timed_range(trip)
    url = Rails.application.routes.url_helpers.trip_url(trip, @url_options)
    {
      "summary" => privacy.redact_text(trip.name),
      "location" => privacy.redact_text(trip.location),
      "description" => url,
      "start" => start_time ? { "dateTime" => start_time.iso8601 } : { "date" => trip.start_date.iso8601 },
      "end" => start_time ? { "dateTime" => (end_time || start_time + 1.hour).iso8601 } : { "date" => (trip.end_date + 1).iso8601 },
      "endTimeUnspecified" => start_time.present? && end_time.nil?,
      "extendedProperties" => { "private" => { MARKER => trip.id.to_s } }
    }
  end

  def matches?(event, payload)
    %w[summary location description].all? { |field| event[field].to_s == payload[field].to_s } &&
      %w[start end].all? { |field| normalized_time(event[field]) == normalized_time(payload[field]) } &&
      !!event["endTimeUnspecified"] == payload["endTimeUnspecified"]
  end

  def normalized_time(value)
    value["date"] || Time.iso8601(value.fetch("dateTime")).utc.iso8601
  end

  def duplicate?(event, payload)
    return true if event["description"].to_s.match?(/#{Regexp.escape(payload.fetch("description"))}(?![[:alnum:]_])/)

    event["summary"].to_s.squish.casecmp?(payload.fetch("summary").squish) &&
      event_date(event.fetch("start")) == event_date(payload.fetch("start"))
  end

  def event_date(value)
    value["date"] || Time.iso8601(value.fetch("dateTime")).in_time_zone(TripCalendar::TIME_ZONE).to_date.iso8601
  end

  class GoogleApi
    class RequestFailed < StandardError; end

    def initialize(calendar_id, credentials)
      @base = "https://www.googleapis.com/calendar/v3/calendars/#{ERB::Util.url_encode(calendar_id)}/events"
      @credentials = credentials
    end

    def events_since(time_min)
      events = []
      query = { timeMin: time_min, singleEvents: true, maxResults: 2500 }
      loop do
        page = request(Net::HTTP::Get, "#{@base}?#{query.to_query}")
        events.concat(page.fetch("items", []))
        break unless (query[:pageToken] = page["nextPageToken"])
      end
      events
    end

    def insert(payload)
      request(Net::HTTP::Post, "#{@base}?sendUpdates=none", payload)
    end

    def update(event, payload)
      request(Net::HTTP::Patch, event_url(event), payload, etag: event.fetch("etag"))
    end

    def remove(event)
      request(Net::HTTP::Delete, event_url(event), etag: event.fetch("etag"))
    end

    private

    def event_url(event)
      "#{@base}/#{ERB::Util.url_encode(event.fetch('id'))}?sendUpdates=none"
    end

    def request(method, url, payload = nil, etag: nil)
      uri = URI(url)
      req = method.new(uri)
      req["Authorization"] = "Bearer #{access_token}"
      req["If-Match"] = etag if etag
      if payload
        req["Content-Type"] = "application/json"
        req.body = JSON.generate(payload)
      end
      execute(uri, req)
    end

    def access_token
      @access_token ||= begin
        client_id, client_secret, refresh_token = @credentials
        uri = URI("https://oauth2.googleapis.com/token")
        req = Net::HTTP::Post.new(uri)
        req.set_form_data(grant_type: "refresh_token", client_id: client_id, client_secret: client_secret, refresh_token: refresh_token)
        execute(uri, req).fetch("access_token")
      end
    end

    def execute(uri, request)
      response = Net::HTTP.start(uri.host, uri.port, use_ssl: true, open_timeout: 5, read_timeout: 10, max_retries: 0) do |http|
        http.request(request)
      end
      unless response.is_a?(Net::HTTPSuccess)
        # Do not log authorization material or remote event contents.
        raise RequestFailed, "Google Calendar #{request.method} to #{uri.host} returned HTTP #{response.code}"
      end
      JSON.parse(response.body) if response.body.present?
    end
  end
end

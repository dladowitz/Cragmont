require "test_helper"

class ClubCalendarSyncTest < ActiveSupport::TestCase
  NOW = Time.iso8601("2031-02-08T16:00:00Z").freeze
  MARKER = ClubCalendarSync::MARKER

  class Calendar
    attr_reader :events, :writes, :since

    def initialize(events = [])
      @events = events
      @writes = []
    end

    def events_since(since)
      @since = since
      events.map(&:deep_dup)
    end

    def insert(payload)
      @writes << :insert
      events << payload.merge("id" => "new-#{events.size}")
    end

    def update(event, payload)
      @writes << :update
      events.find { |item| item["id"] == event["id"] }.merge!(payload)
    end

    def remove(event)
      @writes << :remove
      events.reject! { |item| item["id"] == event["id"] }
    end
  end

  test "sync publishes and edits current trips without duplicating or leaking member links" do
    trip = create_trip(name: "Upcoming trip", end_date: "2031-02-11", whatsapp_group: "https://chat.whatsapp.com/secret")
    create_trip(name: "Draft trip", status: "draft")
    create_trip(name: "Old trip", start_date: "2031-02-01", end_date: "2031-02-02")
    calendar = Calendar.new

    sync(calendar)
    assert_equal "2031-02-08T00:00:00-08:00", calendar.since
    assert_equal [ :insert ], calendar.writes
    assert_equal "2031-02-09", calendar.events.first.dig("start", "date")
    assert_equal "2031-02-12", calendar.events.first.dig("end", "date")
    assert_equal trip.id.to_s, calendar.events.first.dig("extendedProperties", "private", MARKER)
    refute_includes calendar.events.first.to_json, "chat.whatsapp.com"
    refute calendar.events.first.key?("attendees")
    assert_equal "https://staging.example.com/trips/#{trip.id}", calendar.events.first["description"]

    sync(calendar)
    assert_equal [ :insert ], calendar.writes

    trip.update!(name: "Rescheduled trip", start_date: "2031-02-10", end_date: "2031-02-12")
    sync(calendar)
    assert_equal [ :insert, :update ], calendar.writes
    assert_equal "Rescheduled trip", calendar.events.first["summary"]
    assert_equal "2031-02-10", calendar.events.first.dig("start", "date")

    trip.soft_delete!
    sync(calendar)
    assert_equal [ :insert, :update, :remove ], calendar.writes
    assert_empty calendar.events

    trip.restore!
    sync(calendar)
    assert_equal [ :insert, :update, :remove, :insert ], calendar.writes
  end

  test "sync keeps manual matches untouched and removes only managed unpublished events" do
    create_trip(name: "Manual trip")
    unpublished = create_trip(name: "Unpublished", status: "draft")
    other_trip = create_trip(name: "Another date", start_date: "2031-02-10", end_date: "2031-02-10")
    manual = { "id" => "manual", "summary" => "  manual  TRIP ", "start" => { "date" => "2031-02-09" } }
    unrelated = { "id" => "unrelated", "summary" => "Club meeting", "start" => { "date" => "2031-02-09" } }
    removed = unrelated.merge("id" => "owned", "extendedProperties" => { "private" => { MARKER => unpublished.id.to_s } })
    calendar = Calendar.new([ manual, unrelated, removed ])

    sync(calendar)
    assert_equal [ :insert, :remove ], calendar.writes
    assert_equal [ manual, unrelated ], calendar.events.first(2)
    assert_equal other_trip.id.to_s, calendar.events.last.dig("extendedProperties", "private", MARKER)
  end

  test "timed overnight trips preserve local date and compare Google UTC timestamps" do
    create_trip(name: "Overnight gym outing", trip_type: "gym_outing", meeting_time: "22:00", end_time: "01:00", participant_capacity: 6)
    calendar = Calendar.new
    sync(calendar)
    event = calendar.events.first
    assert_equal "2031-02-09T22:00:00-08:00", event.dig("start", "dateTime")
    assert_equal "2031-02-10T01:00:00-08:00", event.dig("end", "dateTime")
    event["start"]["dateTime"] = "2031-02-10T06:00:00Z"
    event["end"]["dateTime"] = "2031-02-10T09:00:00Z"
    sync(calendar)
    assert_equal [ :insert ], calendar.writes
  end

  test "timed trips with no end time send a one-hour event using writable fields" do
    create_trip(name: "Gym outing", trip_type: "gym_outing", meeting_time: "11:00", participant_capacity: 6)
    calendar = Calendar.new

    sync(calendar)
    event = calendar.events.first
    assert_equal "2031-02-09T11:00:00-08:00", event.dig("start", "dateTime")
    assert_equal "2031-02-09T12:00:00-08:00", event.dig("end", "dateTime")
    refute event.key?("endTimeUnspecified")

    sync(calendar)
    assert_equal [ :insert ], calendar.writes
  end

  test "staging can never target the original club calendar" do
    original = ClubCalendarSync::ORIGINAL_CALENDAR_ID
    assert_equal original, ClubCalendarSync.calendar_id(environment: "production", env: {})
    assert_nil ClubCalendarSync.calendar_id(environment: "staging", env: {})
    assert_nil ClubCalendarSync.calendar_id(environment: "staging", env: { "CLUB_CALENDAR_STAGING_ID" => " #{original.upcase} " })
    assert_equal "test-calendar@group.calendar.google.com", ClubCalendarSync.calendar_id(environment: "staging", env: { "CLUB_CALENDAR_STAGING_ID" => "test-calendar@group.calendar.google.com" })
    assert_nil ClubCalendarSync.calendar_id(environment: "development", env: {})
  end

  private

  def create_trip(**attributes)
    Trip.create!({ location: "California", start_date: "2031-02-09", end_date: "2031-02-09", status: "published" }.merge(attributes))
  end

  def sync(calendar)
    ClubCalendarSync.new(api: calendar, now: NOW, url_options: { host: "staging.example.com", protocol: "https" }).run
  end
end

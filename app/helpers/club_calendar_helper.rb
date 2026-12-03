module ClubCalendarHelper
  def club_calendar_url
    "https://calendar.google.com/calendar/embed?#{{
      src: club_calendar_id, ctz: "America/Los_Angeles", showPrint: 0, showTz: 0
    }.to_query}"
  end

  def club_calendar_feed_url
    "https://calendar.google.com/calendar/ical/#{ERB::Util.url_encode(club_calendar_id)}/public/basic.ics"
  end

  private

  def club_calendar_id
    ClubCalendarSync.calendar_id || ClubCalendarSync::ORIGINAL_CALENDAR_ID
  end
end

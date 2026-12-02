module ClubCalendarHelper
  CLUB_CALENDAR_ID = "r3tm7j4075q7a3kqjbqfke4e8c@group.calendar.google.com".freeze

  def club_calendar_url
    "https://calendar.google.com/calendar/embed?#{{
      src: CLUB_CALENDAR_ID, ctz: "America/Los_Angeles", showPrint: 0, showTz: 0
    }.to_query}"
  end

  def club_calendar_feed_url
    "https://calendar.google.com/calendar/ical/#{ERB::Util.url_encode(CLUB_CALENDAR_ID)}/public/basic.ics"
  end
end

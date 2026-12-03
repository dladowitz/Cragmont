class ClubCalendarSyncJob < ApplicationJob
  limits_concurrency to: 1, key: "club_calendar_sync"

  def perform
    ClubCalendarSync.run
  end
end

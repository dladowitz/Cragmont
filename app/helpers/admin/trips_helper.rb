module Admin::TripsHelper
  def admin_trip_status_badge(trip)
    status = trip.deleted? ? "deleted" : trip.status
    ui_badge(status.titleize, class: [ "admin-trip-status", "#{status}-status" ])
  end
end

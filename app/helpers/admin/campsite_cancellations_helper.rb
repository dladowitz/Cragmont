module Admin::CampsiteCancellationsHelper
  def cancellation_site_name(site)
    "#{site.campground.name} Campsite #{site.site_number}"
  end

  def cancellation_trip_dates(trip)
    [ trip.start_date, trip.end_date ].compact.uniq.map { |date| date.strftime("%m/%d/%y") }.join(" – ")
  end
end

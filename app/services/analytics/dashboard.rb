module Analytics
  class Dashboard
    PERIODS = { "7" => "7 days", "30" => "30 days", "90" => "90 days", "6m" => "6 months", "9m" => "9 months" }.freeze
    BREAKDOWNS = { sources: "sessionDefaultChannelGroup", devices: "deviceCategory",
      systems: "operatingSystem", browsers: "browser" }.freeze
    attr_reader :dates, :days, :period, :previous, :trip

    def initialize(days:, trip: nil, client: Client.new)
      @period = PERIODS.key?(days.to_s) ? days.to_s : "30"
      @trip = trip
      today = TripCalendar::TIME_ZONE.today
      start_date = @period.end_with?("m") ? today.months_ago(@period.to_i) : today - @period.to_i
      @dates = start_date..(today - 1)
      @days = (today - start_date).to_i
      @previous = (today - 2 * @days)..(today - @days - 1)
      @reports = client.reports(requests)
    end

    def available?
      @reports.present?
    end

    def metrics
      values = { "Visitors" => 0, "Page views" => 1, "New visitors" => 2 }.transform_values do |index|
        [ :current, :prior ].map { |key| rows(key).first&.dig(index) || 0 } if available?
      end
      values.delete("New visitors") if trip
      values["Confirmed signups"] = totals("confirmed")
      values["Canceled signups"] = totals("canceled")
      values["Waitlisted"] = totals("waitlisted")
      values
    end

    def daily
      counts = rows(:daily).to_h
      dates.zip(previous).map do |current, prior|
        [ current, prior ].map { |date| counts.fetch(date.strftime("%Y%m%d"), 0) }
      end
    end

    def breakdown(key)
      return unless available?

      entries = rows(key).sort_by { |_, count| -count }
      total = entries.sum(&:last)
      return [] if total.zero?

      if entries.length > 5
        entries = entries.take(4) + [ [ "Other", entries.drop(4).sum(&:last) ] ]
      end
      entries.map { |label, count| [ label, (100.0 * count / total).round(1) ] }
    end

    def trip_rows
      unless available?
        ids = counts(dates).keys.map(&:first).uniq
        return Trip.active.where(id: ids).order(:start_date, :id).map { |trip| trip_row(trip) }
      end

      traffic = rows(:trips).filter_map do |path, visitors, views|
        id = path[%r{\A/trips/(\d+)\z}, 1]
        [ id.to_i, visitors, views ] if id
      end
      trips = Trip.active.where(id: traffic.map(&:first)).index_by(&:id)
      traffic.sort_by { |_, visitors, views| [ -visitors, -views ] }.filter_map do |id, visitors, views|
        trip_row(trips[id], visitors, views) if trips[id]
      end.take(10)
    end

    private

    def trip_row(trip, visitors = nil, views = nil)
      totals = %w[confirmed canceled waitlisted].map { |status| counts(dates)[[ trip.id, status ]] }
      [ trip, visitors, views, *totals ]
    end

    def rows(key)
      @reports.fetch(key).fetch("rows", []).map do |row|
        row.fetch("dimensionValues", []).pluck("value") + row.fetch("metricValues").map { |v| v.fetch("value").to_i }
      end
    end

    def totals(status)
      [ dates, previous ].map { |range| counts(range).sum { |(_, state), n| state == status ? n : 0 } }
    end

    def counts(range)
      @counts ||= {}
      @counts[range] ||= begin
        zone = TripCalendar::TIME_ZONE
        window = range.first.in_time_zone(zone)...(range.last + 1).in_time_zone(zone)
        [ CampsiteSignup, DayTripSignup, ClassSignup ].each_with_object(Hash.new(0)) do |model, result|
          scope = model.where(created_at: window, status: %w[confirmed canceled waitlisted], trip_id: trip || Trip.active.select(:id))
          scope.group(:trip_id, :status).count.each { |key, n| result[key] += n }
        end
      end
    end

    def requests
      metrics = %w[totalUsers screenPageViews newUsers]
      reports = {
        current: report(dates, metrics), prior: report(previous, metrics),
        daily: report(previous.first..dates.last, %w[totalUsers], "date")
      }
      BREAKDOWNS.each { |key, dimension| reports[key] = report(dates, %w[sessions], dimension) }
      reports[:trips] = report(dates, %w[totalUsers screenPageViews], "pagePath", "^/trips/[0-9]+$") unless trip
      reports
    end

    def report(range, metrics, dimension = nil, pattern = nil)
      pattern ||= "^/trips/#{trip.id}$" if trip
      filter = { filter: { fieldName: "pagePath", stringFilter: {
        matchType: "FULL_REGEXP", value: pattern || "/admin(/.*)?"
      } } }
      {
        dateRanges: [ { startDate: range.first.iso8601, endDate: range.last.iso8601 } ],
        metrics: metrics.map { |name| { name: name } },
        dimensions: Array(dimension).map { |name| { name: name } },
        dimensionFilter: pattern ? filter : { notExpression: filter }
      }
    end
  end
end

module TripReportsHelper
  def report_trip_label(trip)
    "#{trip.name} (#{report_date_range(trip.start_date, trip.end_date)})"
  end

  def report_date_range(start_date, end_date)
    [ start_date, end_date ].compact_blank.uniq.map { |date| Date.iso8601(date.to_s).to_fs(:long) }.join(" to ")
  end

  # The archive imported dates as part of the title. Display the same date once, in the metadata row.
  def report_title(report, payload)
    title = payload["title"]
    return title unless report.legacy_key.present? && report.trip.nil?

    date = Date.iso8601(payload["start_date"])
    month_names = [ date.strftime("%B"), date.strftime("%b") ]
    month_names << "Sept" if date.month == 9
    month = Regexp.union(month_names)
    title.sub(/\s*-?\s+#{month}\s+#{date.day}(?:st|nd|rd|th)?,\s+#{date.year}\z/i, "").presence || title
  end

  def public_report_path(report)
    report.persisted? ? trip_report_path(report) : trip_trip_report_path(report.trip)
  end

  def report_edit_path(report)
    return_to = request.fullpath unless request.fullpath == admin_trip_reports_path
    if report.persisted?
      edit_admin_trip_report_path(report, return_to: return_to)
    else
      new_admin_trip_report_path(trip_id: report.trip_id, return_to: return_to)
    end
  end

  def featured_trip_report(reports)
    reports.find do |report|
      payload = report.public_payload
      payload["body"].present? && (payload["photos"].present? || report_cover_image(payload))
    end
  end

  def trip_report_excerpt(body)
    html = render_content_page_markdown(body)
    Nokogiri::HTML5.fragment(html).children.map(&:text).join(" ").squish.truncate(185, separator: " ", omission: "…")
  end

  def report_photo_path(report, photo, preview: false)
    preview ? photo_admin_trip_report_path(report, photo_id: photo["id"]) : photo_trip_report_path(report, photo_id: photo["id"])
  end

  # The archive thumbnails are album covers the old site copied once, so the current cover replaces them.
  def report_cover_image(payload)
    @album_covers ||= AlbumCover.with_attached_image.index_by(&:album_url)
    @album_covers[payload["cover_image_url"]]&.image.presence ||
      @album_covers[payload["album_url"]]&.image.presence ||
      report_legacy_image(payload)
  end

  def report_index_cover_url(report, payload, preview: true)
    cover = report_cover_image(payload)
    return image_path(cover) if cover.is_a?(String)
    return url_for(cover) if cover

    photo = Array(payload["photos"]).first
    report_photo_path(report, photo, preview: preview) if photo && report.persisted?
  end

  def report_cover_axis(payload, field)
    value = payload[field].to_s
    TripReport::COVER_POSITION_PATTERN.match?(value) ? value : TripReport::DEFAULT_COVER_POSITION
  end

  def report_cover_position(payload)
    TripReport::COVER_POSITION_FIELDS.map { |field| "#{report_cover_axis(payload, field)}%" }.join(" ")
  end

  def report_legacy_image(payload)
    image = payload["legacy_image"].to_s
    image if image.match?(%r{\Atrip-reports/[a-z0-9-]+\.jpg\z}) && Rails.root.join("app/assets/images", image).file?
  end
end

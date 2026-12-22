module PacificTime
  ZONE = ActiveSupport::TimeZone["America/Los_Angeles"]
  FORMATS = {
    long: "%B %-d, %Y %-I:%M %p %Z",
    short: "%-m/%-d/%y %-I:%M %p %Z",
    short_without_zone: "%-m/%-d/%y %-I:%M %p",
    seconds: "%b %-d, %Y %-I:%M:%S %p %Z"
  }.freeze

  def self.timestamp(value, style = :long)
    value&.in_time_zone(ZONE)&.strftime(FORMATS.fetch(style))
  end

  def self.date(value)
    value&.in_time_zone(ZONE)&.to_date
  end
end

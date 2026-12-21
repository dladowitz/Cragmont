module Admin::MemoryHelper
  def recording_window(recording)
    [ recording.started_at, recording.stopped_at || recording.ends_at ].map { |time| time.utc.strftime("%b %-d, %Y %H:%M:%S") }.join(" – ") + " UTC"
  end

  def database_share(bytes, used)
    return "—" unless bytes && used&.positive?

    number_to_percentage(100.0 * bytes / used, precision: 2)
  end

  def compact_storage_size(bytes)
    return storage_size(bytes) unless bytes&.between?(1_000, 999_999)

    "#{number_with_precision(bytes.fdiv(1_000), precision: 2, strip_insignificant_zeros: true)} KB"
  end

  def storage_size(bytes)
    return "Unknown" unless bytes

    return "#{number_with_delimiter(bytes)} bytes" if bytes < 1_000_000

    unit = bytes >= 1_000_000_000 ? "GB" : "MB"
    value = bytes.fdiv(DatabaseStorage::UNITS.fetch(unit))
    "#{number_with_precision(value, precision: 3, strip_insignificant_zeros: true)} #{unit}"
  end
end

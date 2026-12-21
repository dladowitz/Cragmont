class DatabaseStorage
  UNITS = { "GB" => 1_000_000_000, "GiB" => 1.gigabyte, "MB" => 1_000_000, "MiB" => 1.megabyte }.freeze
  REFERENCE_LIMIT = UNITS.fetch("GB")
  attr_reader :used, :recordings, :override

  def self.measure
    # Count the primary database once, even when queue and cache share it.
    row = ApplicationRecord.connection.select_one(<<~SQL)
      SELECT pg_database_size(current_database()) AS used,
             pg_total_relation_size('memory_recordings'::regclass) +
             pg_total_relation_size('memory_samples'::regclass) AS recordings
    SQL
    new(row["used"], row["recordings"], SiteSetting.current.database_limit_bytes)
  rescue ActiveRecord::StatementInvalid
    new(nil, nil, SiteSetting.current.database_limit_bytes)
  end

  # Only the admin storage panel needs this breakdown. Use relation OIDs so
  # tables with the same name in different schemas are measured separately.
  def largest_tables
    ApplicationRecord.connection.select_all(<<~SQL).to_a
      SELECT t.schemaname AS schema_name, t.relname AS table_name,
             pg_total_relation_size(t.relid) AS total_bytes,
             pg_indexes_size(t.relid) AS index_bytes
      FROM pg_stat_user_tables t
      JOIN pg_class c ON c.oid = t.relid
      WHERE c.relkind = 'r' AND c.relpersistence <> 't'
      ORDER BY total_bytes DESC NULLS LAST, t.schemaname, t.relname
      LIMIT 10
    SQL
  rescue ActiveRecord::StatementInvalid
    nil
  end

  def self.bytes(amount, unit)
    return unless UNITS.key?(unit) && amount.is_a?(String) && amount.match?(/\A\d{1,12}(?:\.\d{1,6})?\z/)

    value = BigDecimal(amount) * UNITS.fetch(unit)
    value.to_i if value.frac.zero? && value.between?(1, 2**63 - 1)
  end

  def initialize(used, recordings, limit)
    @used, @recordings, @override = used, recordings, limit
  end

  def limit
    override || REFERENCE_LIMIT
  end

  def over_threshold?
    used.present? && used * 4 > limit * 3
  end

  def percent
    100.0 * used / limit if used && limit&.positive?
  end

  def remaining
    limit - used if used && limit
  end
end

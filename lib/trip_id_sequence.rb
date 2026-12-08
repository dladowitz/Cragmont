module TripIdSequence
  FIRST_ID = 100_001

  def self.ensure_minimum!(connection)
    connection.transaction do
      # Keep trip inserts from advancing the sequence while we check it.
      connection.execute("LOCK TABLE trips IN SHARE ROW EXCLUSIVE MODE")
      sequence = connection.select_one("SELECT last_value, is_called FROM trips_id_seq")
      next_id = sequence.fetch("last_value") + (sequence.fetch("is_called") ? 1 : 0)
      minimum_id = [ FIRST_ID, connection.select_value("SELECT COALESCE(MAX(id), 0) + 1 FROM trips") ].max
      if next_id < minimum_id
        connection.execute("ALTER SEQUENCE trips_id_seq START WITH #{FIRST_ID} RESTART WITH #{minimum_id}")
      end
    end
  end
end

class MemoryRecording < ApplicationRecord
  HOURS = [ 1, 4, 8, 12 ].freeze
  PERIOD = 30

  has_many :memory_samples
  scope :timed, -> { where.not(ends_at: nil) }
  scope :active, -> { where(stopped_at: nil).where("ends_at IS NULL OR ends_at > ?", Time.current) }

  # Whole PostgreSQL rows, including sample JSON, without allocating shared indexes or pages.
  def self.with_storage_bytes
    # Measure rows before the join. PostgreSQL can repack composite values in a join.
    joins(<<~SQL.squish).select("memory_recordings.*, sizes.storage_bytes")
      JOIN (
        SELECT recording_id, SUM(bytes) AS storage_bytes
        FROM (
          SELECT id AS recording_id, pg_column_size(memory_recordings.*) AS bytes
          FROM memory_recordings WHERE ends_at IS NOT NULL
          UNION ALL
          SELECT memory_recording_id, pg_column_size(memory_samples.*)
          FROM memory_samples
        ) rows_by_recording
        GROUP BY recording_id
      ) sizes ON sizes.recording_id = memory_recordings.id
    SQL
  end

  def self.latest
    active.first || order(Arel.sql("COALESCE(stopped_at, ends_at) DESC")).first
  end

  def self.snapshot
    recording = latest
    now = Time.current
    return { active: false, readings: [] } unless recording

    cutoff = [ recording.stopped_at, recording.ends_at, now ].compact.min
    rows = recording.memory_samples.where("captured_at > ?", cutoff - 30.minutes)
      .order(slot: :desc).limit(60).pluck(:captured_at, :reading)
    { active: recording.active?, id: recording.id, hours: recording.hours, as_of: (cutoff.to_f * 1000).round,
      readings: rows.reverse.map { |time, data| [ (time.to_f * 1000).round, data ] } }
  end

  def self.start!(hours)
    raise ArgumentError unless hours == :ongoing || HOURS.include?(hours)

    transaction do
      connection.execute("LOCK TABLE memory_recordings IN SHARE ROW EXCLUSIVE MODE")
      unless active.exists?
        now = Time.current
        if hours == :ongoing
          rolling = find_or_initialize_by(ends_at: nil)
          rolling.started_at ||= now
          rolling.update!(stopped_at: nil)
          rolling
        else
          create!(started_at: now, ends_at: now + hours.hours)
        end
      end
    end
  end

  def hours
    ((ends_at - started_at) / 1.hour).round if ends_at
  end

  def active?
    !stopped_at && (!ends_at || ends_at > Time.current)
  end

  # Lock the recording before measuring. Never invent samples for missed slots.
  def self.capture(reader: ProcessMemory.new)
    transaction do
      recording = active.lock.first
      unless recording
        PAGE_TIMINGS.stop
        next
      end

      now = Time.current
      next if recording.ends_at && now >= recording.ends_at

      slot = ((now - recording.started_at) / PERIOD).floor
      unless recording.ends_at
        recording.memory_samples.where("slot <= ? OR captured_at <= ?", slot - 60, now - 30.minutes).delete_all
      end
      unless recording.memory_samples.exists?(slot: slot)
        begin
          reading = reader.sample
          counters = reading.slice(:swap_bytes, :pswpin, :pswpout)
          # Some hosts expose SwapPss but no cgroup swap totals. Keep the
          # two baselines separate and skip partial process trees.
          if !reading[:ram_bytes] && reading[:method] == :pss_swap && reading[:skipped] == 0 && !reading[:incomplete_tree]
            total = reading[:groups].values.sum { |group| group[:kib] }
            counters[:process_swap_bytes] = (total - reading.fetch(:process_ram_kib)) * 1024
          end
          reading = reading.merge(PAGE_TIMINGS.rotate(recording.id, slot, counters))
          recording.memory_samples.create!(slot: slot, captured_at: now, reading: reading)
        rescue ProcessMemory::Unavailable
          # A missing row marks a gap in this recording.
        end
      end
      recording.started_at + (slot + 1) * PERIOD
    end
  end
end

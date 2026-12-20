require "test_helper"

class MemoryRecordingTest < ActiveSupport::TestCase
  test "each duration has exact 30 second slots and an exclusive deadline" do
    reader = Struct.new(:sample).new({ method: :mac_rss, groups: { web: { kib: 100, count: 1 } } })
    MemoryRecording::HOURS.each do |hours|
      recording = MemoryRecording.start!(hours)
      assert_nil MemoryRecording.start!(1)
      assert_equal hours, recording.hours
      start = recording.started_at
      travel_to(start, with_usec: true) do
        2.times { assert_in_delta (start + 30).to_f, MemoryRecording.capture(reader: reader).to_f, 0.001 }
      end
      travel_to(start + 31.seconds) { MemoryRecording.capture(reader: reader) }
      travel_to(recording.ends_at - 1.second) { MemoryRecording.capture(reader: reader) }
      travel_to(recording.ends_at + 1.second) { assert_nil MemoryRecording.capture(reader: reader) }
      assert_equal [ 0, 1, hours * 120 - 1 ], recording.memory_samples.order(:slot).pluck(:slot)
      recording.destroy!
      assert_empty MemorySample.where(memory_recording_id: recording.id)
    end
  end

  test "unavailable measurements leave a gap and later captures resume" do
    reader = Object.new
    def reader.sample
      raise ProcessMemory::Unavailable
    end
    recording = MemoryRecording.start!(12)
    assert MemoryRecording.capture(reader: reader)
    assert_empty recording.memory_samples
    travel_to(recording.started_at + 6.hours + 1.second) { MemoryRecording.capture }
    assert_equal 720, recording.memory_samples.sole.slot
  end

  test "ongoing collection shares slots, rolls over, freezes on disable and resumes" do
    recording = MemoryRecording.start!(:ongoing)
    assert_nil MemoryRecording.start!(1)
    assert_nil MemoryRecording.start!(:ongoing)
    reader = Struct.new(:sample).new({ method: :mac_rss, groups: { web: { kib: 100, count: 1 } } })
    62.times do |slot|
      travel_to(recording.started_at + slot * 30 + 1) { MemoryRecording.capture(reader: reader) }
    end
    assert_equal (2..61).to_a, recording.memory_samples.order(:slot).pluck(:slot)
    recording.update!(stopped_at: recording.started_at + 61 * 30 + 2)
    travel_to(recording.started_at + 4.hours) do
      assert_nil MemoryRecording.capture(reader: reader)
      assert_equal 60, MemoryRecording.snapshot[:readings].size
      assert_equal recording, MemoryRecording.start!(:ongoing)
      2.times { MemoryRecording.capture(reader: reader) }
      assert_equal 1, MemorySample.count
    end
  end
end

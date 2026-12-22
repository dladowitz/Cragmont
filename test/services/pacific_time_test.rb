require "test_helper"

class PacificTimeTest < ActiveSupport::TestCase
  test "timestamps and dates follow Pacific time independent of the server zone" do
    Time.use_zone("Tokyo") do
      midnight = Time.utc(2027, 1, 1, 8)
      assert_equal Date.new(2026, 12, 31), PacificTime.date(midnight - 1.second)
      assert_equal "January 1, 2027 12:00 AM PST", PacificTime.timestamp(midnight)
      assert_equal "7/1/27 12:30 PM PDT", PacificTime.timestamp(Time.utc(2027, 7, 1, 19, 30), :short)
      assert_equal "7/1/27 12:30 PM", PacificTime.timestamp(Time.utc(2027, 7, 1, 19, 30), :short_without_zone)
      assert_equal "12/31/26 11:59 PM", PacificTime.timestamp(midnight - 1.minute, :short_without_zone)
      assert_nil PacificTime.timestamp(nil)
    end
  end

  test "the repeated hour at the end of daylight time has distinct labels" do
    first = Time.utc(2026, 11, 1, 8, 30)
    assert_equal "Nov 1, 2026 1:30:00 AM PDT", PacificTime.timestamp(first, :seconds)
    assert_equal "Nov 1, 2026 1:30:00 AM PST", PacificTime.timestamp(first + 1.hour, :seconds)
  end
end

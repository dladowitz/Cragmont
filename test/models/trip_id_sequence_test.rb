require "test_helper"

class TripIdSequenceTest < ActiveSupport::TestCase
  test "new trips start at 100001 and setup never rewinds the sequence" do
    Trip.with_connection do |connection|
      connection.execute("ALTER SEQUENCE trips_id_seq RESTART WITH 1")
      TripIdSequence.ensure_minimum!(connection)

      attributes = { name: "Trip ID test", location: "Yosemite", start_date: "2027-01-02", end_date: "2027-01-03" }
      assert_equal 100_001, Trip.create!(attributes).id
      assert_equal 100_002, Trip.create!(attributes).id
      assert_equal 1, trips(:yosemite).reload.id

      TripIdSequence.ensure_minimum!(connection)
      assert_equal 100_003, Trip.create!(attributes).id

      Trip.create!(attributes.merge(id: 110_000))
      TripIdSequence.ensure_minimum!(connection)
      assert_equal 110_001, Trip.create!(attributes).id
    end
  end
end

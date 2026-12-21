require "test_helper"

class DatabaseStorageTest < ActiveSupport::TestCase
  test "ranks the ten largest user tables including index storage" do
    storage = DatabaseStorage.measure
    tables = storage.largest_tables
    assert_equal 10, tables.size
    assert_equal tables.sort_by { |row| [ -row["total_bytes"], row["schema_name"], row["table_name"] ] }, tables
    tables.each do |row|
      assert_not_includes %w[pg_catalog information_schema], row["schema_name"]
      assert_operator row["index_bytes"], :>=, 0
      assert_operator row["total_bytes"], :>=, row["index_bytes"]
    end
    assert_operator tables.sum { |row| row["total_bytes"] }, :<=, storage.used
  end

  test "verified limits use exact decimal and binary conversions" do
    assert_equal 1_500_000_000, DatabaseStorage.bytes("1.5", "GB")
    assert_equal 1_073_741_824, DatabaseStorage.bytes("1", "GiB")
    assert_equal 1_000_000, DatabaseStorage.bytes("1", "MB")
    assert_equal 1_048_576, DatabaseStorage.bytes("1", "MiB")
    [ "0", "-1", "1e9", "Infinity", "0.00000001", "123456789123", nil ].each do |value|
      assert_nil DatabaseStorage.bytes(value, "GB")
    end
    assert_nil DatabaseStorage.bytes("1", "unverified")
    storage = DatabaseStorage.new(125, 5, 100)
    assert_equal 125, storage.percent
    assert_equal(-25, storage.remaining)
  end

  test "counts the connected database once and uses the verified reference by default" do
    storage = DatabaseStorage.measure
    assert_operator storage.used, :>, 0
    assert_operator storage.recordings, :<=, storage.used
    assert_equal 1_000_000_000, storage.limit
    assert_in_delta storage.used.fdiv(10_000_000), storage.percent, 0.0001
    assert_equal storage.limit - storage.used, storage.remaining
    assert_nil DatabaseStorage.new(nil, nil, 100).percent
    assert_equal 25, DatabaseStorage.new(100, 30, 400).percent
  end
end

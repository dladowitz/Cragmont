require "test_helper"

class CampsiteSignupPricingTest < ActiveSupport::TestCase
  setup do
    @trip = trips(:yosemite)
    @trip.update!(
      first_two_nights_fee: "40",
      extra_night_fee: "15",
      minor_fee: "20",
      minor_extra_night_fee: "5",
      uncounted_minor_age_limit: 13
    )
  end

  test "charges first two nights fee for one or two nights" do
    one_night = price(arrival_date: Date.new(2026, 6, 1), checkout_date: Date.new(2026, 6, 2))
    two_nights = price(arrival_date: Date.new(2026, 6, 1), checkout_date: Date.new(2026, 6, 3))

    assert_equal 4000, one_night.amount_cents
    assert_equal 4000, two_nights.amount_cents
  end

  test "charges extra night fee for nights after the first two" do
    result = price(arrival_date: Date.new(2026, 6, 1), checkout_date: Date.new(2026, 6, 5))

    assert_equal 7000, result.amount_cents
    assert_equal 2, result.extra_night_count
  end

  test "charges adult guests full price" do
    result = price(
      arrival_date: Date.new(2026, 6, 1),
      checkout_date: Date.new(2026, 6, 4),
      adult_guest_count: 2
    )

    assert_equal 3, result.adult_count
    assert_equal 16_500, result.amount_cents
  end

  test "uncounted minors are free and counted minors use configured minor fees" do
    @trip.update!(first_two_nights_fee: "40.01", extra_night_fee: "0", minor_fee: "20.01", minor_extra_night_fee: "0")

    result = price(
      arrival_date: Date.new(2026, 6, 1),
      checkout_date: Date.new(2026, 6, 3),
      minor_ages: [ 12, 13 ]
    )

    assert_equal 1, result.free_minor_count
    assert_equal 1, result.counted_minor_count
    assert_equal 2001, result.counted_minor_unit_amount_cents
    assert_equal 6002, result.amount_cents
  end

  test "counted minors use configured extra night fee after the first two nights" do
    result = price(
      arrival_date: Date.new(2026, 6, 1),
      checkout_date: Date.new(2026, 6, 5),
      minor_ages: [ 13 ]
    )

    assert_equal 2, result.extra_night_count
    assert_equal 3000, result.counted_minor_unit_amount_cents
    assert_equal 10_000, result.amount_cents
  end

  test "snapshot preserves the pricing inputs" do
    result = price(
      arrival_date: Date.new(2026, 6, 1),
      checkout_date: Date.new(2026, 6, 5),
      adult_guest_count: 1,
      minor_ages: [ 14 ]
    )

    assert_equal 17_000, result.amount_cents
    assert_equal 2, result.snapshot["adult_count"]
    assert_equal 1, result.snapshot["counted_minor_count"]
    assert_equal 2, result.snapshot["extra_night_count"]
    assert_equal 4000, result.snapshot["first_two_nights_fee_cents"]
    assert_equal 500, result.snapshot["minor_extra_night_fee_cents"]
  end

  test "the rounded fee on the final charge leaves the original subtotal" do
    [ 1, 999, 3000, 5000, 6000, 10_001 ].each do |subtotal|
      @trip.update!(first_two_nights_fee_cents: subtotal)
      result = price(arrival_date: @trip.start_date, checkout_date: @trip.start_date + 1.day, charge_processing_fee: true)
      processor_fee = (result.amount_cents * 349 + 5_000) / 10_000 + 49
      assert_equal subtotal, result.amount_cents - processor_fee
    end
  end

  test "the fee is rounded once for the entire party and never applies to a free trip" do
    dates = { arrival_date: @trip.start_date, checkout_date: @trip.start_date + 1.day }
    result = price(**dates, adult_guest_count: 1, minor_ages: [ 12, 13 ], charge_processing_fee: true)
    assert_equal 412, result.processing_fee_cents
    assert_equal 10_412, result.amount_cents
    assert_equal result.amount_cents, result.line_items.sum { |item| item["total_cents"] }
    @trip.update!(first_two_nights_fee: "50")
    assert_equal 232, price(**dates, charge_processing_fee: true).processing_fee_cents
    @trip.update!(first_two_nights_fee: "0")
    assert price(**dates, charge_processing_fee: true).free?
  end

  private

  def price(**attributes)
    CampsiteSignupPricing.call(trip: @trip, **attributes)
  end
end

class MoveCampingSettingsToTrips < ActiveRecord::Migration[8.1]
  def up
    add_column :trips, :camping_member_priority_days, :integer, default: 15, null: false
    add_column :trips, :uncounted_minor_age_limit, :integer, default: 13, null: false
    add_column :trips, :first_two_nights_fee_cents, :integer, default: 0, null: false
    add_column :trips, :extra_night_fee_cents, :integer, default: 0, null: false
    add_column :trips, :minor_fee_cents, :integer, default: 0, null: false
    add_column :trips, :minor_extra_night_fee_cents, :integer, default: 0, null: false

    add_check_constraint :trips,
      "camping_member_priority_days BETWEEN 0 AND 365",
      name: "trips_camping_member_priority_days_range"
    add_check_constraint :trips,
      "uncounted_minor_age_limit BETWEEN 0 AND 17",
      name: "trips_uncounted_minor_age_limit_range"
    add_check_constraint :trips,
      "first_two_nights_fee_cents >= 0 AND extra_night_fee_cents >= 0 AND minor_fee_cents >= 0 AND minor_extra_night_fee_cents >= 0",
      name: "trips_camping_fees_nonnegative"

    execute <<~SQL.squish
      UPDATE trips
      SET camping_member_priority_days = settings.camping_member_priority_days,
          uncounted_minor_age_limit = settings.uncounted_minor_age_limit,
          first_two_nights_fee_cents = settings.first_two_nights_fee_cents,
          extra_night_fee_cents = settings.extra_night_fee_cents,
          minor_fee_cents = settings.minor_fee_cents,
          minor_extra_night_fee_cents = settings.minor_extra_night_fee_cents
      FROM (SELECT * FROM site_settings ORDER BY id LIMIT 1) AS settings
    SQL

    remove_check_constraint :site_settings, name: "camping_member_priority_days_range"
    remove_column :site_settings, :minor_extra_night_fee_cents
    remove_column :site_settings, :minor_fee_cents
    remove_column :site_settings, :extra_night_fee_cents
    remove_column :site_settings, :first_two_nights_fee_cents
    remove_column :site_settings, :uncounted_minor_age_limit
    remove_column :site_settings, :camping_member_priority_days
  end

  def down
    add_column :site_settings, :camping_member_priority_days, :integer, default: 15, null: false unless column_exists?(:site_settings, :camping_member_priority_days)
    add_column :site_settings, :uncounted_minor_age_limit, :integer, default: 13, null: false unless column_exists?(:site_settings, :uncounted_minor_age_limit)
    add_column :site_settings, :first_two_nights_fee_cents, :integer, default: 0, null: false unless column_exists?(:site_settings, :first_two_nights_fee_cents)
    add_column :site_settings, :extra_night_fee_cents, :integer, default: 0, null: false unless column_exists?(:site_settings, :extra_night_fee_cents)
    add_column :site_settings, :minor_fee_cents, :integer, default: 0, null: false unless column_exists?(:site_settings, :minor_fee_cents)
    add_column :site_settings, :minor_extra_night_fee_cents, :integer, default: 0, null: false unless column_exists?(:site_settings, :minor_extra_night_fee_cents)
    unless check_constraint_exists?(:site_settings, name: "camping_member_priority_days_range")
      add_check_constraint :site_settings,
        "camping_member_priority_days BETWEEN 0 AND 365",
        name: "camping_member_priority_days_range"
    end

    execute <<~SQL.squish
      UPDATE site_settings
      SET camping_member_priority_days = trip.camping_member_priority_days,
          uncounted_minor_age_limit = trip.uncounted_minor_age_limit,
          first_two_nights_fee_cents = trip.first_two_nights_fee_cents,
          extra_night_fee_cents = trip.extra_night_fee_cents,
          minor_fee_cents = trip.minor_fee_cents,
          minor_extra_night_fee_cents = trip.minor_extra_night_fee_cents
      FROM (SELECT * FROM trips WHERE trip_type = 'camping' ORDER BY id LIMIT 1) AS trip
    SQL

    remove_check_constraint :trips, name: "trips_camping_fees_nonnegative"
    remove_check_constraint :trips, name: "trips_uncounted_minor_age_limit_range"
    remove_check_constraint :trips, name: "trips_camping_member_priority_days_range"
    remove_column :trips, :minor_extra_night_fee_cents
    remove_column :trips, :minor_fee_cents
    remove_column :trips, :extra_night_fee_cents
    remove_column :trips, :first_two_nights_fee_cents
    remove_column :trips, :uncounted_minor_age_limit
    remove_column :trips, :camping_member_priority_days
  end
end

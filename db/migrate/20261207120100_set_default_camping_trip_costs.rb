class SetDefaultCampingTripCosts < ActiveRecord::Migration[8.1]
  def change
    change_column_default :trips, :uncounted_minor_age_limit, from: 13, to: 10
    change_column_default :trips, :first_two_nights_fee_cents, from: 0, to: 3_000
    change_column_default :trips, :extra_night_fee_cents, from: 0, to: 1_000
    change_column_default :trips, :minor_fee_cents, from: 0, to: 1_500
    change_column_default :trips, :minor_extra_night_fee_cents, from: 0, to: 500
  end
end

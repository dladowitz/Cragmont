class CampsiteSignupMinor < ApplicationRecord
  belongs_to :campsite_signup

  validates :first_name, :last_name, :relationship, presence: true
  validates :age, presence: true, numericality: { only_integer: true, greater_than_or_equal_to: 0, less_than: 18 }

  def full_name
    [ first_name, last_name ].compact_blank.join(" ")
  end

  def public_name
    "#{first_name} #{last_name.to_s.first}."
  end

  def capacity_counted?
    age.to_i >= trip.uncounted_minor_age_limit
  end

  def uncounted_for_capacity?
    age.to_i < trip.uncounted_minor_age_limit
  end

  private

  def trip
    campsite_signup.trip || campsite_signup.campsite&.trip
  end
end

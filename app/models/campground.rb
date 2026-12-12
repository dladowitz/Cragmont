class Campground < ApplicationRecord
  has_many :campsites, dependent: :restrict_with_error

  has_many :reimbursement_requests, dependent: :restrict_with_error

  validates :name, :location, presence: true

  def yosemite?
    location.to_s.strip.casecmp?("Yosemite National Park")
  end
end

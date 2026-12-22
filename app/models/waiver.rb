class Waiver < ApplicationRecord
  TYPES = %w[annual_adult trip_minor].freeze

  belongs_to :user, -> { with_deleted }, optional: true
  belongs_to :waiver_version, optional: true
  belongs_to :waiver_reset, optional: true

  belongs_to :trip, optional: true
  belongs_to :campsite_signup, optional: true
  has_many :waiver_minors, dependent: :destroy

  has_one_attached :document
  has_one_attached :signature_image

  enum :waiver_type, TYPES.index_with(&:itself)

  scope :signed, -> { where.not(waiver_signed_at: nil) }
  scope :current_first, -> { order(waiver_signed_at: :desc, id: :desc) }
  scope :for_year, ->(year) { where(waiver_year: year) }

  before_validation :snapshot_signer, on: :create
  validates :user, presence: true, on: :create
  validates :waiver_year, presence: true, numericality: { only_integer: true }
  validates :waiver_type, presence: true, inclusion: { in: TYPES }
  validates :waiver_signed_at, presence: true

  def current?
    document.attached? && waiver_signed_at.present?
  end

  def document_filename
    signed_on = PacificTime.date(waiver_signed_at || Time.current).iso8601
    parts = [
      signed_on,
      filename_part(waiver_signer_name),
      waiver_year
    ]
    parts << filename_part(trip.name) if trip.present?
    parts << id
    parts.join("-") + ".pdf"
  end

  def version_label
    waiver_version&.number || "Historical (version unknown)"
  end

  def year_and_version
    [ waiver_year, waiver_version&.number ].compact.join(" · ")
  end

  def display_type
    trip_minor? ? "Trip with minors" : "Annual adult"
  end

  def minors_summary
    minors = waiver_minors.to_a
    minors = campsite_signup.campsite_signup_minors.to_a if minors.empty? && campsite_signup&.includes_minors?
    return "None" if minors.empty?

    minors.map(&:full_name).to_sentence
  end

  private

  def snapshot_signer
    self.signer_key = user_id
    self.signer_email = user&.email
    self.waiver_signer_name ||= user&.full_name
  end

  def filename_part(value)
    value.to_s.strip.gsub(/[^A-Za-z0-9]+/, "-").gsub(/\A-|-+\z/, "").presence || "Unknown"
  end
end

class ReimbursementRequest < ApplicationRecord
  STATUSES = %w[pending paid denied].freeze
  STATUS_FILTERS = (STATUSES + [ "all" ]).freeze
  RECEIPT_TYPES = %w[image/jpeg image/png image/webp].freeze
  MAX_RECEIPT_SIZE = 10.megabytes

  belongs_to :user, -> { with_deleted }
  belongs_to :campground
  belongs_to :campsite, optional: true
  belongs_to :denied_by, -> { with_deleted }, class_name: "User", optional: true
  belongs_to :last_confirmed_by, -> { with_deleted }, class_name: "User", optional: true
  belongs_to :campsite_created_by, -> { with_deleted }, class_name: "User", optional: true
  has_one :campsite_reimbursement
  has_many_attached :receipts

  enum :status, STATUSES.index_with(&:itself), default: "pending"

  normalizes :campsite_number, :registration_number, with: ->(value) { value.strip.presence }

  normalizes :denial_reason, with: ->(value) { value.strip.presence }
  validates :denial_reason, presence: true, if: :denied?
  validates :arrival_date, :checkout_date, presence: true
  validates :checkout_date, comparison: { greater_than: :arrival_date }, if: -> { arrival_date && checkout_date }
  validates :fees_paid, numericality: { greater_than: 0, less_than: 10_000_000_000 }
  validate :valid_currency
  # Older Yosemite requests can still change status without a campsite number.
  validates :campsite_number, presence: true, if: :yosemite?, on: :create
  validates :registration_number, presence: true, if: :yosemite?
  validate :valid_receipts

  REVIEW_FIELDS = %w[user campground campsite_number arrival_date checkout_date registration_number fees_paid].freeze

  CORRECTIONS = %w[campground_id campsite_number arrival_date checkout_date registration_number fees_paid].freeze

  def review_version
    Digest::SHA256.hexdigest([ id, status, campsite_id, user_id, field_confirmations.sort, *attributes.values_at(*CORRECTIONS) ].to_json)
  end

  def correct_details(attributes, review_changes, reviewer)
    return false unless reviewable?

    assign_attributes(attributes)
    previous_checks = confirmed_fields
    self.field_confirmations = field_confirmations.slice(*REVIEW_FIELDS)
    review_changes.each do |field, checked|
      next unless REVIEW_FIELDS.include?(field)

      if checked == "1"
        field_confirmations[field] ||= reviewer.id
      else
        field_confirmations.delete(field)
      end
    end
    return false unless valid?

    if yosemite? && campsite_number.blank?
      errors.add(:campsite_number, "is required for Yosemite National Park")
      return false
    end

    self.last_confirmed_by = reviewer if (confirmed_fields - previous_checks).any?
    save!
  end

  def confirmed_fields
    REVIEW_FIELDS.select { |field| field_confirmations[field].present? }
  end

  def confirmed?
    confirmed_fields.size == REVIEW_FIELDS.size
  end

  def ready_for_payment?
    pending? && confirmed?
  end

  def reviewable?
    campsite_id.nil? && (pending? || paid?) && !reimbursement_attempt&.active?
  end

  def denied_on
    denied_at&.in_time_zone(TripCalendar::TIME_ZONE)&.to_date
  end

  def deniable?
    pending? && reviewable?
  end

  def review_label
    return "View Campsite Details" unless reviewable?

    paid? ? "Edit Campsite Details" : "Confirm Campsite Details"
  end

  def available_for_trip?
    campsite_id.nil? && (pending? || (paid? && reimbursement_attempt&.succeeded?))
  end

  def reimbursement_attempt
    campsite_reimbursement&.current_attempt
  end

  def registration_reimbursed?
    paid?
  end

  def reimbursement_completed_at
    reimbursement_attempt&.completed_at if paid?
  end

  def reimbursement_date
    reimbursement_attempt&.completed_on if paid?
  end

  def registration_fee_cents
    (fees_paid * 100).to_i
  end

  alias_method :registered_by, :user
  alias_attribute :site_number, :campsite_number

  def matching_trips
    Trip.active.camping.where(status: %w[published draft])
      .where("start_date <= ? AND end_date >= ?", arrival_date, checkout_date)
      .order(:start_date, :name, :id)
  end

  def build_trip_campsite
    Campsite.new(campground: campground, site_number: campsite_number, registered_by: user,
      arrival_date: arrival_date, checkout_date: checkout_date, registration_number: registration_number,
      registration_fee_cents: registration_fee_cents)
  end

  def yosemite?
    campground&.yosemite?
  end

  def receipt_uploads=(uploads)
    files = uploads.compact_blank
    @invalid_receipt = files.any? do |file|
      !file.respond_to?(:tempfile) || file.size > MAX_RECEIPT_SIZE ||
        !RECEIPT_TYPES.include?(Marcel::MimeType.for(file.tempfile))
    end
    self.receipts = files unless @invalid_receipt
  end

  private

  def valid_receipts
    if @invalid_receipt
      errors.add(:receipts, "must be JPG, PNG, or WebP images of 10 MB or less each")
    elsif yosemite? && !receipts.attached?
      errors.add(:receipts, "must include at least one confirmation image")
    end
  end

  def valid_currency
    return if fees_paid_before_type_cast.blank? || fees_paid_before_type_cast.to_s.match?(/\A\d*(?:\.\d{1,2})?\z/)

    errors.add(:fees_paid, "must be a dollar amount with at most two decimal places")
  end
end

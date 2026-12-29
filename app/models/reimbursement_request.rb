class ReimbursementRequest < ApplicationRecord
  CANCELLATION_DENIAL_REASON = "The campsite has been canceled.".freeze
  DESCRIPTION_LIMIT = 1000
  STATUSES = %w[pending paid denied withdrawn].freeze
  STATUS_FILTERS = (STATUSES + [ "all" ]).freeze
  RECEIPT_TYPES = %w[image/jpeg image/png image/webp application/pdf].freeze

  belongs_to :user, -> { with_deleted }
  belongs_to :campsite_cancellation, optional: true
  has_one :canceled_campsite, through: :campsite_cancellation, source: :campsite
  attr_readonly :campsite_cancellation_id
  validate :eligible_cancellation_fee, on: :create, if: :campsite_cancellation_id?

  belongs_to :campground, optional: true
  belongs_to :campsite, optional: true
  belongs_to :denied_by, -> { with_deleted }, class_name: "User", optional: true
  belongs_to :last_confirmed_by, -> { with_deleted }, class_name: "User", optional: true
  belongs_to :campsite_created_by, -> { with_deleted }, class_name: "User", optional: true
  has_one :campsite_reimbursement
  has_many_attached :receipts

  enum :status, STATUSES.index_with(&:itself), default: "pending"
  enum :request_type, %w[campsite_registration club_expense].index_with(&:itself), validate: true
  attr_readonly :request_type, :submission_key

  normalizes :campsite_number, :registration_number, :description, :paid_to, with: ->(value) { value.strip.presence }

  normalizes :denial_reason, with: ->(value) { value.strip.presence }
  validates :denial_reason, presence: true, if: :denied?
  with_options if: :campsite_registration? do
    validates :campground, :arrival_date, :checkout_date, presence: true
    validates :expense_date, :description, :paid_to, absence: true
  end
  validates :checkout_date, comparison: { greater_than: :arrival_date }, if: -> { arrival_date && checkout_date }
  with_options if: :club_expense? do
    validates :expense_date, :description, presence: true
    validates :description, length: { maximum: DESCRIPTION_LIMIT }
    validates :paid_to, length: { maximum: 255 }
    validates :campground_id, :arrival_date, :checkout_date, :campsite_number, :registration_number,
      :campsite_id, :campsite_created_by_id, absence: true
    # The payment ledger stores cents in a signed 32-bit integer.
    validates :fees_paid, numericality: { less_than_or_equal_to: 21_474_836.47 }
  end
  validates :fees_paid, numericality: { greater_than: 0, less_than: 10_000_000_000 }
  validate :valid_currency
  # A campground may be flagged after submission. Leave status and trip changes on older requests intact.
  with_options on: %i[create member_edit campsite_review] do
    validates :campsite_number, :registration_number, presence: true, if: :confirmation_required?
    validate :valid_receipts
  end

  REVIEW_FIELDS = %w[user campground campsite_number arrival_date checkout_date registration_number fees_paid].freeze
  EXPENSE_REVIEW_FIELDS = %w[user expense_date paid_to description fees_paid].freeze
  TRIP_STATUSES = %w[draft published].freeze

  # Confirmations are keyed by field and store the reviewing user's ID. A
  # legacy key (e.g. location) cannot stand in for a missing required field.
  scope :confirmed_reservations, -> {
    REVIEW_FIELDS.reduce(campsite_registration) do |requests, field|
      requests.where("COALESCE(field_confirmations ->> ?, '') ~ '^[1-9][0-9]*$'", field)
    end
  }
  scope :finance_pending, -> { pending.merge(club_expense.or(confirmed_reservations)) }

  def review_fields
    club_expense? ? EXPENSE_REVIEW_FIELDS : REVIEW_FIELDS
  end

  def correction_fields
    return %w[expense_date fees_paid] if campsite_cancellation_id?

    review_fields.excluding("user").map { |field| field == "campground" ? "campground_id" : field }
  end

  def review_version
    parts = [ id, updated_at&.iso8601(6), request_type, status, campsite_id, user_id, field_confirmations.sort,
      receipts_attachments.map(&:id).sort, *attributes.values_at(*correction_fields) ]
    parts.push(campsite&.cache_key_with_version, campsite&.reimbursement_attempt&.cache_key_with_version) if campsite_id?
    Digest::SHA256.hexdigest(parts.to_json)
  end

  def member_editable?
    pending? && reviewable? && !reimbursement_attempt&.succeeded?
  end

  # The controller locks the owner's request and checks the version before applying changes.
  def update_from_member(attributes, uploads:, remove_ids:)
    assign_attributes(attributes)
    receipts_changed = uploads.any? || remove_ids.any?
    if receipts_changed
      removed, kept = receipts_attachments.partition { |receipt| remove_ids.include?(receipt.id.to_s) }
      raise ActiveRecord::RecordNotFound unless removed.size == remove_ids.size

      assign_receipts(kept.map(&:blob), uploads)
    end

    if changed? || receipts_changed
      self.field_confirmations = {}
      self.last_confirmed_by = nil
    end
    save(context: :member_edit)
  end

  def correct_details(attributes, review_changes, reviewer)
    return false unless campsite_registration? && reviewable?

    assign_attributes(attributes)
    previous_checks = confirmed_fields
    self.field_confirmations = field_confirmations.slice(*review_fields)
    review_changes.each do |field, checked|
      next unless review_fields.include?(field)

      if checked == "1"
        field_confirmations[field] = reviewer.id unless previous_checks.include?(field)
      else
        field_confirmations.delete(field)
      end
    end
    self.last_confirmed_by = reviewer if (confirmed_fields - previous_checks).any?
    self.finance_review_started_at ||= Time.current if ready_for_payment?
    save(context: :campsite_review)
  end

  def confirmed_fields
    review_fields.select { |field| field_confirmations[field].to_s.match?(/\A[1-9][0-9]*\z/) }
  end

  def confirmed?
    confirmed_fields.size == review_fields.size
  end

  def ready_for_payment?
    pending? && (club_expense? || confirmed?)
  end

  # Once linked, the campsite owns the payment history. A changed amount or
  # recipient must be reconciled on the trip before using the request screen.
  def manual_reimbursement_available?
    return false unless ready_for_payment? && registration_fee_cents.between?(1, 2_147_483_647)
    if campsite
      return false if campsite.cancellation_requested?
      return false if campsite.registered_by_id != user_id || campsite.registration_fee_cents != registration_fee_cents
      return false if campsite.registration_reimbursed?
    end

    attempt = (campsite || self).reimbursement_attempt
    !attempt&.active? && !attempt&.succeeded?
  end

  def manual_reimbursement_version
    return unless manual_reimbursement_available?

    attempt = (campsite || self).reimbursement_attempt
    Digest::SHA256.hexdigest([ review_version, campsite&.cache_key_with_version, attempt&.cache_key_with_version ].to_json)
  end

  def payment_link_version
    parts = [ manual_reimbursement_version, user.payout_destination&.cache_key_with_version,
      (campsite || self).campground&.cache_key_with_version ]
    if campsite_cancellation_id?
      parts.push(canceled_campsite.cache_key_with_version, canceled_campsite.campground.cache_key_with_version)
    end
    Digest::SHA256.hexdigest(parts.to_json)
  end

  def reviewable?
    campsite_id.nil? && (pending? || paid?) && !reimbursement_attempt&.active?
  end

  def denied_on
    PacificTime.date(denied_at)
  end

  def deniable?
    return false unless pending?
    return false if campsite_id? && (!campsite || campsite.registration_reimbursed_at? || campsite.registration_reimbursed?)

    attempt = (campsite || self).reimbursement_attempt
    !attempt&.active? && !attempt&.succeeded?
  end

  def deny_reimbursement(reviewer:, reason:, version:)
    transaction do
      # Match payment lock order. A linked site's ledger owns its payout attempts.
      linked_id = campsite_id
      Campsite.lock.find_by(id: linked_id) if linked_id
      lock!
      next unless campsite_id == linked_id && deniable? && version == review_version

      record_denial(reviewer, reason)
    end
  end

  def deny_for_cancellation!(cancellation)
    return unless cancellation.confirmed_at? && !cancellation.reimbursed?

    transaction do
      Campsite.lock.find(cancellation.campsite_id)
      lock!
      next unless campsite_registration? && campsite_id == cancellation.campsite_id && deniable?

      raise ActiveRecord::RecordInvalid.new(self) unless record_denial(nil, CANCELLATION_DENIAL_REASON)
    end
  end

  def automatic_cancellation_denial?
    denied? && denied_by_id.nil? && denial_reason == CANCELLATION_DENIAL_REASON && campsite&.campsite_cancellation&.confirmed_at?
  end

  def review_label(short: false)
    if club_expense? || !reviewable?
      return "View details" if short

      return club_expense? ? "View expense details" : "View Campsite Details"
    end

    return "View details" if short && pending? && confirmed?

    paid? ? "Edit Campsite Details" : "Confirm Campsite Details"
  end

  def expense_label
    club_expense? ? description : campground&.name
  end

  def available_for_trip?
    campsite_registration? && campsite_id.nil? && (pending? || (paid? && reimbursement_attempt&.succeeded?))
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
    return Trip.none unless campsite_registration?

    Trip.active.camping.where(status: TRIP_STATUSES)
      .where("start_date <= ? AND end_date >= ?", arrival_date, checkout_date)
      .order(:start_date, :name, :id)
  end

  def build_trip_campsite
    return unless campsite_registration?

    Campsite.new(campground: campground, site_number: campsite_number, registered_by: user,
      arrival_date: arrival_date, checkout_date: checkout_date, registration_number: registration_number,
      registration_fee_cents: registration_fee_cents)
  end

  # Both trip workflows hold the request lock through the campsite and ledger writes.
  def add_campsite_to_trip(site, created_by:)
    unless available_for_trip? && confirmed?
      site.errors.add(:base, "Confirm every request field before adding the campsite.")
      return false
    end
    if site.overlapping_reservation?
      site.errors.add(:base, "This campsite is already on the trip for those dates.")
      return false
    end
    return false unless site.save

    campsite_reimbursement&.update!(reimbursement_request: nil, campsite: site)
    update!(campsite: site, campsite_created_by: created_by)
  end

  def confirmation_required?
    campsite_registration? && campground&.recreation_gov?
  end

  def receipt_limit_mb
    club_expense? ? 5 : 10
  end

  def receipt_uploads=(uploads)
    assign_receipts([], uploads.compact_blank)
  end

  private

  def record_denial(reviewer, reason)
    update(status: :denied, denied_by: reviewer, denied_at: Time.current, denial_reason: reason)
  end

  def eligible_cancellation_fee
    unless club_expense? && CampsiteCancellation.fee_eligible.exists?(id: campsite_cancellation_id, holder_id: user_id)
      errors.add(:campsite_cancellation, "is unavailable for reimbursement")
    end
  end

  def assign_receipts(kept, uploads)
    @invalid_receipt = uploads.any? { |file| !valid_receipt_upload?(file) }
    self.receipts = kept + uploads unless @invalid_receipt
  end

  def valid_receipt_upload?(file)
    return false unless file.is_a?(ActionDispatch::Http::UploadedFile) && file.size.between?(1, receipt_limit_mb.megabytes)

    type = Marcel::MimeType.for(file.tempfile)
    return false unless RECEIPT_TYPES.include?(type)

    pdf_name = File.extname(file.original_filename.to_s).casecmp?(".pdf")
    return !pdf_name unless type == "application/pdf"

    # Marcel recognizes a PDF header even in a truncated file. Check its end marker too.
    pdf_name && File.binread(file.path, 1024, [ file.size - 1024, 0 ].max).include?("%%EOF")
  end

  def valid_receipts
    if @invalid_receipt
      errors.add(:receipts, "must be PDF, JPG, PNG, or WebP files of #{receipt_limit_mb} MB or less each")
    elsif confirmation_required? && !receipts.attached?
      errors.add(:receipts, "must include at least one confirmation receipt")
    end
  end

  def valid_currency
    return if fees_paid_before_type_cast.blank? || fees_paid_before_type_cast.to_s.match?(/\A\d*(?:\.\d{1,2})?\z/)

    errors.add(:fees_paid, "must be a dollar amount with at most two decimal places")
  end
end

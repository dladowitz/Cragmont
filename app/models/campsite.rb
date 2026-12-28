class Campsite < ApplicationRecord
  belongs_to :trip
  belongs_to :campground
  belongs_to :registered_by, -> { with_deleted }, class_name: "User", optional: true, inverse_of: :registered_campsites
  belongs_to :registration_reimbursed_by, -> { with_deleted }, class_name: "User", optional: true
  belongs_to :registration_reimbursement_recorded_by, -> { with_deleted }, class_name: "User", optional: true
  has_one :campsite_cancellation
  has_one :reimbursement_request
  has_one :campsite_reimbursement
  has_one :group_campfire_trip,
    class_name: "Trip",
    foreign_key: :group_campfire_campsite_id,
    dependent: :nullify,
    inverse_of: :group_campfire_campsite
  has_many :campsite_signups
  has_many :participants, through: :campsite_signups, source: :user
  has_many :parking_spots,
    -> { ordered },
    class_name: "CampsiteParkingSpot",
    inverse_of: :campsite

  NEW_FORM_CAPACITIES = { participant_capacity: 6, car_capacity: 2 }.freeze
  REIMBURSEMENT_METHODS = CampsiteReimbursementAttempt::METHODS

  scope :at_recreation_gov_campgrounds, -> { joins(:campground).where(campgrounds: { recreation_gov: true }) }
  # Mirror reimbursement_completed_at for filtering before pagination. A returned
  # or failed latest attempt supersedes any older manual reimbursement date.
  scope :registration_reimbursed, -> {
    where(<<~SQL.squish)
      COALESCE((
        SELECT attempts.status = 'succeeded' AND attempts.completed_at IS NOT NULL
        FROM campsite_reimbursements AS reimbursements
        JOIN campsite_reimbursement_attempts AS attempts
          ON attempts.campsite_reimbursement_id = reimbursements.id
        WHERE reimbursements.campsite_id = campsites.id
        ORDER BY attempts.id DESC
        LIMIT 1
      ), campsites.registration_reimbursed_at IS NOT NULL)
    SQL
  }

  normalizes :campsite_url, with: ->(value) { value.strip.presence }

  before_destroy :preserve_reimbursement_history
  before_destroy :detach_canceled_signups

  validates :site_number, :arrival_date, :checkout_date, presence: true
  validates :participant_capacity,
    presence: true,
    numericality: { only_integer: true, greater_than_or_equal_to: 0, less_than_or_equal_to: 50 }
  validates :car_capacity,
    presence: true,
    numericality: { only_integer: true, greater_than_or_equal_to: 0 }
  validates :registration_fee_cents, numericality: { only_integer: true, greater_than_or_equal_to: 0 }
  validates :registration_reimbursement_method, inclusion: { in: REIMBURSEMENT_METHODS.keys }, allow_blank: true
  validate :campsite_url_is_http, if: -> { campsite_url.present? }
  validate :reimbursement_details_complete
  validate :preserve_canceled_reservation, on: :update
  validate :car_capacity_can_cover_assigned_parking_spots
  validate :checkout_date_after_arrival_date
  validate :reservation_dates_within_trip_dates

  after_create :sync_parking_spots!
  after_update :sync_parking_spots!, if: :saved_change_to_car_capacity?

  def registration_fee
    BigDecimal(registration_fee_cents.to_i.to_s) / 100
  end

  def registration_fee=(amount)
    normalized_amount = amount.to_s.delete("$,").strip
    self.registration_fee_cents = normalized_amount.present? ? (BigDecimal(normalized_amount) * 100).round : 0
  end

  def cancellation_requested?
    campsite_cancellation.present?
  end

  def cancellation_version
    Digest::SHA256.hexdigest([ cache_key_with_version, registered_by&.cache_key_with_version,
      reimbursement_attempt&.cache_key_with_version ].to_json)
  end

  def cancellation_blocker
    return "Cancellation already requested." if cancellation_requested?
    count = active_participant_count
    if count.positive?
      return "#{count} #{'participant'.pluralize(count)}. Move all participants to another campsite before requesting cancellation."
    end
    return "Resolve the in-flight payout first." if reimbursement_attempt&.active?
    return "Set an active reservation holder with an email first." unless registered_by && !registered_by.deleted_at? && registered_by.email.present?
    if reimbursement_attempt&.succeeded? && reimbursement_attempt.recipient_id != registered_by_id
      return "The payout recipient and reservation holder differ. Reconcile the reimbursement first."
    end
    if reimbursement_request&.paid? && !registration_reimbursed?
      "Reconcile the paid request with the campsite first."
    end
  end

  def reimbursable_registration?
    return false if cancellation_requested? && !registration_reimbursed?

    registration_fee_cents.positive? && !reimbursement_request&.denied?
  end

  def manual_reimbursement_version
    return if cancellation_requested?
    return unless registration_fee_cents.positive? && !registration_reimbursed? && !reimbursement_attempt&.active?
    return if reimbursement_request && !reimbursement_request.ready_for_payment?

    Digest::SHA256.hexdigest([ cache_key_with_version, registered_by_id, registration_fee_cents,
      reimbursement_request&.cache_key_with_version, reimbursement_attempt&.cache_key_with_version ].to_json)
  end

  # A holder may confirm only the full, reviewed amount for their own reservation.
  def member_reimbursement_version
    return unless member_report_matches_reservation? && !reimbursement_attempt&.succeeded?

    manual_reimbursement_version
  end

  def member_correction_version
    attempt = reimbursement_attempt
    return unless attempt&.member_reported? && attempt.succeeded? && attempt.completed_at?
    return unless attempt.initiated_by_id == registered_by_id && attempt.amount_cents == registration_fee_cents
    return unless member_report_matches_reservation?
    return if reimbursement_request && !(reimbursement_request.paid? && reimbursement_request.confirmed?)

    Digest::SHA256.hexdigest([ cache_key_with_version, registered_by_id, registration_fee_cents,
      reimbursement_request&.cache_key_with_version, attempt.cache_key_with_version, attempt.status ].to_json)
  end

  def payment_link_version
    version = manual_reimbursement_version
    return unless version && registered_by && !registered_by.deleted_at?
    return if reimbursement_request && (reimbursement_request.user_id != registered_by_id ||
      reimbursement_request.registration_fee_cents != registration_fee_cents)

    destination = registered_by.payout_destination
    return unless destination&.confirmed_at && destination.recipient_type_supported?
    return if destination.paypal_me? && !PayoutDestination::PAYPAL_ME_HANDLE.match?(destination.identifier_for_payout)

    Digest::SHA256.hexdigest([ version, destination.cache_key_with_version, campground.cache_key_with_version ].to_json)
  end

  def registration_reimbursed?
    reimbursement_completed_at.present?
  end

  def overlapping_reservation?
    trip.campsites.where.not(id: id).where(campground_id: campground_id)
      .where("LOWER(TRIM(site_number)) = ?", site_number.to_s.strip.downcase)
      .where("arrival_date < ? AND checkout_date > ?", checkout_date, arrival_date).exists?
  end

  def reimbursement_attempt
    campsite_reimbursement&.current_attempt
  end

  def reimbursement_completed_at
    attempt = reimbursement_attempt
    return registration_reimbursed_at unless attempt

    attempt.completed_at if attempt.succeeded?
  end

  def registration_reimbursement_method_label
    reimbursement_attempt&.method_label || REIMBURSEMENT_METHODS.fetch(registration_reimbursement_method, "None")
  end

  def reimbursement_date
    attempt = reimbursement_attempt
    return registration_reimbursed_at&.to_date unless attempt

    attempt.completed_on if attempt.succeeded?
  end

  def confirmed_signup_count
    confirmed_capacity_count
  end

  # Each guest has a separate signup. Even minors exempt from capacity are campers.
  def active_participant_count
    signups = if campsite_signups.loaded?
      campsite_signups.reject(&:canceled?)
    else
      campsite_signups.active.includes(:campsite_signup_minors)
    end
    signups.sum { |signup| 1 + signup.campsite_signup_minors.size }
  end

  def confirmed_capacity_count
    confirmed_signups_with_minors.sum(&:capacity_count)
  end

  def confirmed_uncounted_minor_count
    confirmed_signups_with_minors.sum(&:uncounted_minor_count)
  end

  def available_participant_capacity
    return 0 if cancellation_requested?

    [ participant_capacity - held_capacity_count, 0 ].max
  end

  def held_capacity_count
    capacity_holding_signups_with_minors.sum(&:capacity_count)
  end

  def capacity_full?
    available_participant_capacity.zero?
  end

  def signups_locked?
    signups_locked_at.present?
  end

  def direct_signup_available?
    !signups_locked? && available_participant_capacity.positive?
  end

  def waitlist_signup_required?
    signups_locked? || capacity_full?
  end

  def lock_signups!
    return if direct_signups_enabled_until_full?

    update!(signups_locked_at: Time.current) if signups_locked_at.blank?
  end

  def lock_signups_if_full!
    return unless capacity_full?

    if direct_signups_enabled_until_full?
      enable_waitlist_mode!
    else
      lock_signups!
    end
  end

  def enable_direct_signups_until_full!
    update!(direct_signups_enabled_until_full: true, signups_locked_at: nil)
  end

  def enable_waitlist_mode!
    update!(direct_signups_enabled_until_full: false, signups_locked_at: Time.current)
  end

  def available_for_waitlist_confirmation?(signup)
    available_participant_capacity >= signup.party_capacity_count
  end

  def confirmed_signups
    campsite_signups.confirmed.includes(:user, :campsite_signup_minors).order(created_at: :asc)
  end

  def waitlisted_signups
    campsite_signups.waitlisted.includes(:user, :campsite_signup_minors).order(created_at: :asc)
  end

  def pending_payment_signups
    campsite_signups.pending_payment.includes(:user, :campsite_signup_minors).order(created_at: :asc)
  end

  def assigned_parking_spot_count
    parking_spots.select(&:assigned?).size
  end

  def first_come_first_serve_parking_spot_count
    parking_spots.select(&:first_come_first_serve?).size
  end

  def configured_parking_spot_count
    parking_spots.reject(&:unassigned?).size
  end

  def sync_parking_spots!
    return if car_capacity.blank?

    current_count = parking_spots.reload.size
    target_count = car_capacity.to_i

    if current_count < target_count
      ((current_count + 1)..target_count).each do |position|
        parking_spots.create!(position: position)
      end
    elsif current_count > target_count
      parking_spots.where("position > ?", target_count).where.not(status: "assigned").destroy_all
    end
  end

  def delete_blocked_by_participants?
    campsite_signups.active.exists?
  end

  def deletion_blocked_message
    return "This campsite has cancellation history." if cancellation_requested?

    if delete_blocked_by_participants?
      "Cannot delete campsite with participants signed up. Remove them or move to the waitlist first"
    elsif (campsite_reimbursement && !reimbursement_request) || registration_reimbursed_at.present?
      "This campsite has reimbursement history that cannot be transferred to a request."
    end
  end

  private

  def member_report_matches_reservation?
    return false unless registered_by_id && registration_fee_cents.to_i.positive?
    return false if cancellation_requested? || trip.deleted? || !trip.camping?
    return false if reimbursement_attempt && reimbursement_attempt.recipient_id != registered_by_id
    return true unless reimbursement_request

    reimbursement_request.campsite_registration? && reimbursement_request.user_id == registered_by_id &&
      reimbursement_request.registration_fee_cents == registration_fee_cents
  end

  def preserve_canceled_reservation
    fields = %w[trip_id campground_id registered_by_id registration_fee_cents registration_number site_number
      arrival_date checkout_date registration_reimbursed_at]
    return unless (changes.keys & fields).any?
    return unless Campsite.lock.find(id).cancellation_requested?

    errors.add(:base, "Reservation details cannot change after cancellation is requested.")
  end

  def campsite_url_is_http
    unless ApplicationController.helpers.safe_external_url(campsite_url)
      errors.add(:campsite_url, "must be a valid http:// or https:// URL")
    end
  end

  def preserve_reimbursement_history
    if (message = deletion_blocked_message)
      errors.add(:base, message)
      throw :abort
    end

    return unless campsite_reimbursement

    # Serialize with payout updates while moving the ledger back to the original request.
    campsite_reimbursement.attempts.lock.first
    reimbursement_request.lock!
    campsite_reimbursement.update!(campsite: nil, reimbursement_request: reimbursement_request)
    # The campsite foreign key on the request is cleared by ON DELETE SET NULL.
  end

  def detach_canceled_signups
    campsite_signups.canceled.update_all(campsite_id: nil, updated_at: Time.current)
  end

  def confirmed_signups_with_minors
    return campsite_signups.select(&:confirmed?) if campsite_signups.loaded?

    campsite_signups.confirmed.includes(:campsite_signup_minors)
  end

  def capacity_holding_signups_with_minors
    return campsite_signups.select(&:capacity_holding?) if campsite_signups.loaded?

    campsite_signups.capacity_holding.includes(:campsite_signup_minors)
  end

  def checkout_date_after_arrival_date
    return if arrival_date.blank? || checkout_date.blank?
    return if checkout_date > arrival_date

    errors.add(:checkout_date, "must be after the arrival date")
  end

  def reservation_dates_within_trip_dates
    return if trip.blank?

    validate_trip_date_range(:arrival_date, arrival_date)
    validate_trip_date_range(:checkout_date, checkout_date)
  end

  def validate_trip_date_range(attribute, value)
    return if value.blank? || trip.start_date.blank? || trip.end_date.blank?
    return if value.between?(trip.start_date, trip.end_date)

    errors.add(attribute, "must be within the trip dates")
  end

  def reimbursement_details_complete
    return unless reimbursement_started?

    errors.add(:registration_reimbursed_at, "can't be blank") if registration_reimbursed_at.blank?
    errors.add(:registration_reimbursement_method, "must be selected") if registration_reimbursement_method.blank?

    # Account deletion can clear legacy user links after the ledger captured both names.
    if registration_reimbursed_at_in_database.blank? || will_save_change_to_registration_reimbursed_by_id?
      errors.add(:registration_reimbursed_by, "must be selected") if registration_reimbursed_by.blank?
    end
    if registration_reimbursed_at_in_database.blank? || will_save_change_to_registration_reimbursement_recorded_by_id?
      errors.add(:registration_reimbursement_recorded_by, "must be selected") if registration_reimbursement_recorded_by.blank?
    end
  end

  def reimbursement_started?
    registration_reimbursed_at.present? ||
      registration_reimbursed_by.present? ||
      registration_reimbursement_method.present? ||
      registration_reimbursement_recorded_by.present? ||
      registration_reimbursement_notes.present?
  end

  def car_capacity_can_cover_assigned_parking_spots
    return if car_capacity.blank? || new_record?

    assigned_position = parking_spots.where(status: "assigned").maximum(:position)
    return if assigned_position.blank? || assigned_position <= car_capacity

    errors.add(:car_capacity, "cannot be below assigned parking spots")
  end
end

class CampsiteCancellation < ApplicationRecord
  class Unavailable < StandardError; end

  RESERVATIONS_URL = "https://www.recreation.gov/account/reservations"
  REMINDER_LIMIT = 3
  REMINDER_INTERVAL = 7.days
  TYPICAL_FEE_CENTS = 1_000
  belongs_to :campsite
  belongs_to :holder, class_name: "User", optional: true
  belongs_to :requested_by, -> { with_deleted }, class_name: "User", optional: true
  belongs_to :reviewed_by, -> { with_deleted }, class_name: "User", optional: true
  belongs_to :reimbursement_attempt, class_name: "CampsiteReimbursementAttempt", optional: true

  has_one :fee_request, -> { where.not(status: "withdrawn") }, class_name: "ReimbursementRequest"

  scope :fee_eligible, -> {
    where(reimbursed_cents: 0, reimbursement_attempt_id: nil).where.not(confirmed_at: nil)
  }

  def fee_label
    "#{campsite.campground.name} · Campsite #{campsite.site_number} · Arrival #{campsite.arrival_date.to_fs(:long)}"
  end

  generates_token_for :holder, expires_in: 90.days do
    holder_id
  end

  after_create_commit :schedule_cancellation_reminder
  after_update :deny_pending_registration, if: :newly_confirmed?
  after_update_commit :notify_confirmation, if: :newly_confirmed?

  def reminders_enabled?
    return false if reminders_stopped_at? || settled? || no_refund_reported_at? || payout_reversed?
    return reimbursed? && reminders_sent < REMINDER_LIMIT if confirmed_at?

    cancellation_reminders_sent < REMINDER_LIMIT && campsite.arrival_date > PacificTime.date(Time.current)
  end

  def schedule_cancellation_reminder
    return if confirmed_at? || !reminders_enabled?

    due = REMINDER_INTERVAL.from_now
    return if PacificTime.date(due) >= campsite.arrival_date

    CampsiteCancellationReminderJob.set(wait_until: due).perform_later(id, cancellation_reminders_sent)
  end

  def stop_reminders!
    with_lock do
      raise Unavailable, "Automatic reminders are already inactive." unless reminders_enabled?

      update!(reminders_stopped_at: Time.current)
    end
  end

  def awaiting_repayment?
    confirmed_at? && reimbursed? && !settled? && !no_refund_reported_at? && !payout_reversed?
  end

  def holder_action_required?(user)
    holder_id == user.id && holder_available? && !payout_reversed? && !settled? && !no_refund_reported_at?
  end

  def self.estimate_for(paid_cents)
    [ paid_cents - TYPICAL_FEE_CENTS, 0 ].max
  end

  def self.request!(trip, ids, actor, versions:)
    transaction do
      trip.lock!
      policy = TripPolicy.new(actor, trip)
      raise Pundit::NotAuthorizedError unless policy.follow_up_campsite_cancellations?
      unless policy.request_campsite_cancellations?
        raise Unavailable, "New cancellations are only available for trips starting after today in Pacific time."
      end
      unless ids.is_a?(Array) && ids.size == 1 && ids.first.to_s.match?(/\A[1-9]\d{0,18}\z/)
        raise Unavailable, "Choose exactly one campsite on this trip."
      end
      site = trip.campsites.lock.find_by(id: ids.first)
      raise Unavailable, "Choose exactly one campsite on this trip." unless site

      unless Campground.lock.find(site.campground_id).recreation_gov?
        raise Unavailable, "Only campsites at Recreation.gov campgrounds can be requested for cancellation."
      end

      attempt = site.campsite_reimbursement&.attempts&.lock&.first
      if (reason = site.cancellation_blocker)
        raise Unavailable, "Campsite #{site.site_number} — #{reason}"
      end

      if versions[site.id.to_s] != site.cancellation_version
        raise Unavailable, "The reservation or reimbursement changed. Review the campsite again."
      end

      paid = site.registration_reimbursed? ? (attempt&.amount_cents || site.registration_fee_cents) : 0
      create!(campsite: site, holder: site.registered_by, requested_by: actor,
        reimbursement_attempt: (attempt if attempt&.succeeded?), reimbursed_cents: paid,
        estimated_cents: estimate_for(paid))
    end
  end

  def cancel_by_date
    campsite.arrival_date.prev_day(2)
  end

  def label
    "#{campsite.campground.name} site #{campsite.site_number}"
  end

  def holder_available?
    holder.present? && !holder.deleted_at? && holder.email.present? && holder_id == campsite.registered_by_id
  end

  def payout_reversed?
    reimbursement_attempt.present? && !reimbursement_attempt.succeeded?
  end

  def reimbursed?
    reimbursed_cents.positive?
  end

  def settled?
    paid_at? || reviewed_at? || (!reimbursed? && confirmed_at?)
  end

  def variance_cents
    returned_cents.to_i - estimated_cents if paid_at? || no_refund_reported_at?
  end

  def status_label
    return "Payout reversed · needs review" if payout_reversed?
    return "Repaid" if paid_at?
    return "No refund · reviewed" if reviewed_at?
    return "No refund · needs review" if no_refund_reported_at?
    return "Awaiting cancellation" unless confirmed_at?

    reimbursed? ? "Canceled · awaiting repayment" : "Canceled · no repayment due"
  end

  def review!(actor)
    with_lock do
      raise Pundit::NotAuthorizedError unless TripPolicy.new(actor, campsite.trip).reimburse_campsites?
      raise Unavailable, "There is no open no-refund report." unless no_refund_reported_at? && !settled?

      update!(reviewed_at: Time.current, reviewed_by: actor)
    end
  end

  def send_request
    raise Unavailable, "Reconcile the original payout first." if payout_reversed?
    raise Unavailable, "The reservation holder is unavailable." unless holder_available?

    CampsiteCancellationMailer.with(cancellation: self).request_cancellation.deliver_later
  end

  private

  def newly_confirmed?
    confirmed_at? && saved_change_to_confirmed_at?(from: nil)
  end

  def deny_pending_registration
    return if reimbursed?

    ReimbursementRequest.campsite_registration.pending.find_by(campsite_id: campsite_id)&.deny_for_cancellation!(self)
  end

  def notify_confirmation
    ReimbursementSubscription.campsite_cancellation.ids.each do |subscription_id|
      CampsiteCancellationMailer.confirmed(id, subscription_id).deliver_later
    end
    return unless reminders_enabled?

    CampsiteRepaymentReminderJob.set(wait_until: confirmed_at + REMINDER_INTERVAL).perform_later(id)
  end
end

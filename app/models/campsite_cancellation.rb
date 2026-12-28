class CampsiteCancellation < ApplicationRecord
  class Unavailable < StandardError; end

  TYPICAL_FEE_CENTS = 1_000
  belongs_to :campsite
  belongs_to :holder, class_name: "User", optional: true
  belongs_to :requested_by, -> { with_deleted }, class_name: "User", optional: true
  belongs_to :reviewed_by, -> { with_deleted }, class_name: "User", optional: true
  belongs_to :reimbursement_attempt, class_name: "CampsiteReimbursementAttempt", optional: true

  generates_token_for :holder, expires_in: 90.days do
    holder_id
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
      sites = trip.campsites.where(id: ids).order(:id).lock.to_a
      raise Unavailable, "Choose at least one campsite on this trip." if sites.empty? || sites.map { |s| s.id.to_s }.sort != ids.sort

      # Keep the campground designation stable until the entire batch commits.
      campgrounds = Campground.where(id: sites.map(&:campground_id)).order(:id).lock.index_by(&:id)
      unless sites.all? { |site| campgrounds[site.campground_id]&.recreation_gov? }
        raise Unavailable, "Only campsites at Recreation.gov campgrounds can be requested for cancellation."
      end

      sites.map do |site|
        attempt = site.campsite_reimbursement&.attempts&.lock&.first
        if (reason = site.cancellation_blocker)
          raise Unavailable, "Campsite #{site.site_number} — #{reason}"
        end

        if versions[site.id.to_s] != site.cancellation_version
          raise Unavailable, "The reservation or reimbursement changed. Review the sites again."
        end

        paid = site.registration_reimbursed? ? (attempt&.amount_cents || site.registration_fee_cents) : 0
        create!(campsite: site, holder: site.registered_by, requested_by: actor,
          reimbursement_attempt: (attempt if attempt&.succeeded?), reimbursed_cents: paid,
          estimated_cents: estimate_for(paid))
      end
    end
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
    return "Cancellation requested" unless confirmed_at?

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
end

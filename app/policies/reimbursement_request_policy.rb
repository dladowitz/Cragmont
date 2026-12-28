class ReimbursementRequestPolicy < ApplicationPolicy
  def index?
    global_finance_admin?
  end

  def payable?
    index? && record.manual_reimbursement_available? && (!record.campsite || TripPolicy.new(user, record.campsite.trip).reimburse_campsites?)
  end

  def open_venmo?
    return false unless payable? && !record.user.deleted_at?

    destination = record.user.payout_destination
    destination&.wallet == "venmo" && destination.confirmed_at.present? && destination.recipient_type_supported?
  end

  def open_paypal_me?
    return false unless payable? && !record.user.deleted_at?

    destination = record.user.payout_destination
    destination&.paypal_me? && destination.confirmed_at.present? && PayoutDestination::PAYPAL_ME_HANDLE.match?(destination.identifier_for_payout)
  end

  def manage_campsite_notifications?
    global_trip_admin?
  end

  def campsite_review?
    global_trip_admin? || (finance_admin? && user.coordinated_trips.exists?)
  end

  def deny_reservation?
    global_trip_admin? && review_reservation? && record.deniable?
  end

  def review_reservation?
    return false unless record.campsite_registration? && !record.campsite_id? && (record.pending? || record.paid?)

    global_trip_admin? || (finance_admin? && record.matching_trips.where(campsite_coordinator: user).exists?)
  end

  # A Finance Admin who also coordinates trips may only work on reservations
  # covered by an assigned camping trip. Coordination alone grants no access.
  class CampsiteReviewScope < ApplicationPolicy::Scope
    def resolve
      work = scope.campsite_registration.where(campsite_id: nil, status: %w[pending paid])
      return work if user.site_admin_access? || user.trip_admin?
      return scope.none unless user.finance_admin?

      trips = user.coordinated_trips.active.camping.where(status: ReimbursementRequest::TRIP_STATUSES)
      work.where(trips.where("trips.start_date <= reimbursement_requests.arrival_date AND trips.end_date >= reimbursement_requests.checkout_date").arel.exists)
    end
  end
end

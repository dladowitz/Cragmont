module Admin::TripsHelper
  def cancellation_fee_status(claim)
    return "Not requested" unless claim
    return "Request denied" if claim.denied?

    attempt = claim.reimbursement_attempt
    if attempt&.succeeded? || (claim.paid? && !attempt)
      return "Paid · #{format_cents(attempt&.amount_cents || claim.registration_fee_cents)}"
    end

    status = attempt ? "Payout: #{attempt.status_label}" : "Awaiting payment"
    "#{status} · #{format_cents(claim.registration_fee_cents)}"
  end

  def admin_trip_status_badge(trip)
    status = trip.deleted? ? "deleted" : trip.status
    ui_badge(status.titleize, class: [ "admin-trip-status", "#{status}-status" ])
  end
end

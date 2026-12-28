module MyCampsitesHelper
  def campsite_reimbursement_payer(site)
    attempt = site.reimbursement_attempt
    return "Cragmont via PayPal" if attempt&.automated?

    name = if attempt
      attempt.manual_sender_name.presence || attempt.manual_sender&.full_name
    else
      site.registration_reimbursed_by&.full_name
    end
    name.presence || "Unknown"
  end

  def campsite_task_status(site)
    record = site.campsite_cancellation
    return "Payment #{site.reimbursement_attempt.status_label.downcase}" unless record
    return "Cancellation requested" unless record.confirmed_at?

    record.stripe_session_id? ? "Check payment status" : "Refund needed"
  end

  def cancellation_action_label(record)
    return "Please cancel this campsite" unless record.confirmed_at?

    record.stripe_session_id? ? "Review card payment" : "Return refund or report no refund"
  end

  def cancellation_fee_request_link(record)
    return unless record.holder_id == current_user.id && record.confirmed_at? && record.reimbursed_cents.zero?
    return if record.reimbursement_attempt_id || record.fee_request

    link_to "Request cancellation fee", new_reimbursement_path(request_type: "cancellation_fee", campsite_cancellation_id: record.id),
      data: { turbo_frame: "_top" }
  end

  def paid_cancellation_fee(claim)
    return unless claim && claim.user_id == current_user.id && !claim.denied?

    attempt = claim.reimbursement_attempt
    if attempt
      return unless attempt.succeeded? && attempt.recipient_id == current_user.id
    elsif !claim.paid?
      return
    end

    { amount: format_cents(attempt&.amount_cents || claim.registration_fee_cents),
      recipient: attempt&.recipient_name.presence || current_user.full_name }
  end

  def profile_campsite_dates(site)
    arrival_format = site.arrival_date.year == site.checkout_date.year ? "%b %-d" : "%b %-d, %Y"
    "#{site.arrival_date.strftime(arrival_format)} – #{site.checkout_date.strftime("%b %-d, %Y")}"
  end

  def campsite_reservation_number(site)
    request = site.reimbursement_request
    return if site.campsite_cancellation && site.campsite_cancellation.holder_id != site.registered_by_id
    return if request && request.user_id != site.registered_by_id
    return if site.reimbursement_attempt && site.reimbursement_attempt.recipient_id != site.registered_by_id

    site.registration_number.presence || request&.registration_number.presence
  end

  def profile_reimbursement_status(site)
    attempt = site.reimbursement_attempt
    request = site.reimbursement_request
    # A corrected reservation can still have the previous holder's payment history.
    return "Check with Finance" if attempt && attempt.recipient_id != site.registered_by_id

    if site.registration_reimbursed?
      date = site.reimbursement_date
      return unless date

      return time_tag(date) do
        safe_join([
          tag.span(date.strftime("%b %-d, %Y"), class: "paid-date-full"),
          tag.span(date.strftime("%-m/%-d/%y"), class: "paid-date-short")
        ])
      end
    end
    if request && request.user_id == site.registered_by_id
      if request.denied?
        label = site.cancellation_requested? ? "Reimbursement denied" : "Request denied"
        return ui_badge(label, tone: :danger, class: "campsite-request-denied")
      end
      return "Request withdrawn" if request.withdrawn?
    end
    return if site.cancellation_requested?
    return "Check with Finance" if attempt&.succeeded?
    return "Marked as not reimbursed" if attempt&.retracted?
    return "Payment #{attempt.status_label.downcase}" if attempt
    return unless request && request.user_id == site.registered_by_id
    return "Check with Finance" if request.paid?
    return "Check with Finance" unless site.member_reimbursement_version

    "Request #{request.status}"
  end
end

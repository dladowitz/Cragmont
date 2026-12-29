module Admin::UsersHelper
  GROUP_RESULTS = {
    "added" => [ "Added", :success ],
    "removed" => [ "Removed", :success ],
    "already_present" => [ "Already a member", :success ],
    "already_absent" => [ "Already absent", :success ],
    "protected" => [ "Protected or mismatched entry", :danger ],
    "review" => [ "Review Google response", :danger ],
    "invalid_address" => [ "Missing or invalid email", :danger ],
    "disabled" => [ "Group sync disabled", :danger ],
    "failed" => [ "Sync failed", :danger ],
    "queue_failed" => [ "Could not queue", :danger ],
    "superseded" => [ "Canceled or expired", :warning ]
  }.freeze

  def group_change_badge(change)
    return GROUP_RESULTS.fetch(change.status) unless change.status == "pending"
    return [ "Expired", :danger ] if change.created_at <= 15.minutes.ago

    [ change.attempts.zero? ? "Pending" : "Retry pending", :warning ]
  end

  def reservation_payment_status(site)
    attempt = site.reimbursement_attempt
    return ui_badge("Check with Finance", tone: :warning) if attempt && attempt.recipient_id != site.registered_by_id
    if site.registration_reimbursed?
      date = site.reimbursement_date
      return safe_join([ ui_badge("Paid", tone: :success), tag.div(time_tag(date, reimbursement_history_date(date))) ])
    end
    if attempt && !attempt.retracted?
      return ui_badge(attempt.status_label, tone: attempt.active? ? :warning : :danger)
    end

    request = site.reimbursement_request
    if request && request.user_id == site.registered_by_id
      return ui_badge("Request denied", tone: :danger) if request.denied?
      return ui_badge("Request withdrawn") if request.withdrawn?
      return ui_badge("Check with Finance", tone: :warning) if request.paid?
    end
    return ui_badge("No fee") if site.registration_fee_cents.zero?

    ui_badge("Not reimbursed", tone: :warning)
  end

  def user_history_path(parameter, page, anchor)
    pages = { reservations_page: @reservations.page, requests_page: @requests&.page }
    financial_activity_admin_user_path(@user, **pages.merge(parameter => page), anchor: anchor)
  end
end

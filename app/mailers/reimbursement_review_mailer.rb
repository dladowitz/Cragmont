class ReimbursementReviewMailer < ApplicationMailer
  def new_request(request_id, subscription_id)
    subscription = ReimbursementSubscription.find_by(id: subscription_id)
    return unless subscription && !subscription.campsite_cancellation? && ReimbursementSubscription.eligible?(subscription.user, subscription.inbox)

    submission = ReimbursementRequest.find_by(id: request_id)
    return unless submission&.pending?

    @finance = subscription.finance?
    if @finance
      return unless submission.ready_for_payment? && submission.manual_reimbursement_available?

      @url = edit_admin_reimbursement_request_url(submission)
      @action = "View details to pay or record reimbursement"
    else
      return unless submission.campsite_registration? && !submission.confirmed? && submission.reviewable?

      @url = edit_admin_campsite_review_url(submission)
      @action = "Review campsite reservation"
    end

    # Only include review fields. Account details and files stay behind sign-in.
    @details = { "Requested by" => submission.user.full_name.squish }
    @details["Submitted"] = PacificTime.timestamp(submission.created_at) if @finance
    summary = submission.club_expense? ? expense_details(submission) : campsite_details(submission, @finance)
    @details["Supporting documents"] = submission.receipts_attachments.count
    @details.transform_values! { |value| value.presence || "Not provided" }

    separator = submission.club_expense? ? " — " : ": "
    mail(to: subscription.user.email, subject: [ @title, summary.presence ].compact.join(separator))
  end

  private

  def campsite_details(submission, finance)
    @title = finance ? "Campsite ready for reimbursement" : "New campsite reservation for review"
    name = submission.campground&.name.to_s.squish.presence
    number = submission.campsite&.site_number.presence || submission.campsite_number
    @details.merge!(
      "Campground" => name,
      "Location" => submission.campground&.location,
      "Campsite #" => number
    )
    @details["Registration #"] = submission.registration_number if finance
    @details.merge!(
      "Arrival" => submission.arrival_date&.to_fs(:long),
      "Checkout" => submission.checkout_date&.to_fs(:long),
      "Fees paid" => ActiveSupport::NumberHelper.number_to_currency(submission.fees_paid)
    )
    if submission.last_confirmed_by
      label = finance ? "Campsite details confirmed by" : "Confirmed by"
      @details[label] = submission.last_confirmed_by.full_name
    end
    @details["Trip"] = submission.campsite.trip.name if finance && submission.campsite
    site = number.to_s.squish.sub(/\A(?:(?:campsite|site)\b\s*|#\s*)+/i, "").presence
    [ name, ("site #{site}" if site) ].compact.join(", ")
  end

  def expense_details(submission)
    @title = "Club expense ready for finance"
    @details.merge!(
      "Original expense paid to" => submission.paid_to,
      "Description" => submission.description,
      "Expense date" => submission.expense_date&.to_fs(:long),
      "Amount" => ActiveSupport::NumberHelper.number_to_currency(submission.fees_paid)
    )
    submission.paid_to.to_s.squish
  end
end

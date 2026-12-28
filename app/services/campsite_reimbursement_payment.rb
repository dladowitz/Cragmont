class CampsiteReimbursementPayment
  class Unavailable < StandardError; end

  DESTINATION_UPDATE_MESSAGE = "The person listed under Registered by needs to update their reimbursement account."

  def initialize(subject, actor)
    @subject = subject
    @actor = actor
  end

  def review
    ensure_available!
    raise Unavailable, "Automated payouts are unavailable." unless PaypalPayoutsClient.sending_enabled?
    raise Unavailable, "Enter a positive reimbursement amount first." unless @subject.registration_fee_cents.positive?

    recipient = @subject.registered_by
    raise Unavailable, "Set Registered by to the person who paid for the campsite." unless recipient

    raise Unavailable, "Restore the recipient’s account before sending a payout." if recipient.deleted_at?

    destination = recipient.reload_payout_destination
    raise Unavailable, "The recipient must confirm a reimbursement account first." unless destination&.confirmed_at
    raise Unavailable, "PayPal.Me requires a manual reimbursement." if destination.paypal_me?
    unless destination.automated_payout_supported?
      raise Unavailable, club_expense? ? "The requester needs to update their reimbursement account." : DESTINATION_UPDATE_MESSAGE
    end

    [ destination, verifier.generate(review_terms(destination), expires_in: 15.minutes) ]
  end

  def queue!(token)
    attempt = @subject.with_lock do
      destination, = review
      destination.lock!
      unless destination.automated_payout_supported? && verifier.verified(token.to_s) == review_terms(destination)
        raise Unavailable, "The payout details changed or the review expired. Review the payout again."
      end

      payout_key = SecureRandom.uuid
      ledger.attempts.create!(snapshot.merge(
        source: "paypal", method: destination.wallet, status: "queued",
        destination_identifier: destination.identifier_for_payout, destination_confirmed_at: destination.confirmed_at,
        venmo_recipient_type: destination.venmo_recipient_type, paypal_recipient_type: destination.paypal_recipient_type,
        paypal_environment: PaypalPayoutsClient.environment, sender_batch_id: "batch-#{payout_key}",
        sender_item_id: "item-#{payout_key}", request_id: payout_key
      ))
    end
    PaypalPayoutJob.perform_later(attempt.id)
    attempt
  rescue ActiveRecord::RecordNotFound
    raise Unavailable, "The payout destination changed. Review the payout again."
  end

  def cancel_queued!
    @subject.with_lock do
      ensure_finance_access!
      attempt = @subject.reimbursement_attempt
      raise Unavailable, "There is no queued payout to cancel." unless attempt

      attempt.with_lock do
        unless attempt.status == "queued" && attempt.submitted_at.nil?
          raise Unavailable, "PayPal submission has already started. Check the payout status before sending again."
        end

        attempt.update!(status: "canceled")
      end
    end
  end

  def record_manual!(sender_id:, method:, date:, notes:, reference:, from_request: nil, version: nil)
    @subject.with_lock do
      submission = ensure_available!
      if (from_request && submission != from_request) || stale_recording?(from_request ? submission : @subject, version)
        raise Unavailable, "The request or its payment history changed. Review the saved details before recording a payment."
      end
      raise Unavailable, "Enter a positive reimbursement amount first." unless @subject.registration_fee_cents.positive?

      record_completed!(source: "manual", sender_id:, method:, date:, notes:, reference:)
    end
  end

  # This entry point can only record an already received payment. Sending and
  # recording on behalf of another person always require Finance authorization.
  def report_received!(sender_id:, method:, date:, version:, notes: nil)
    with_holder_lock do
      ensure_payment_open!
      if version.blank? || version != @subject.member_reimbursement_version
        raise Unavailable, "This reservation changed. Review the current details before confirming."
      end

      record_completed!(source: "member_reported", sender_id:, method:, date:, notes:)
    end
  end

  def retract_report!(version:)
    with_holder_lock do
      ReimbursementRequest.lock.find_by(campsite_id: @subject.id)
      if version.blank? || version != @subject.member_correction_version
        raise Unavailable, "This reimbursement changed. Review the latest details."
      end

      @subject.reimbursement_attempt.update!(status: "retracted")
    end
  end

  private

  def with_holder_lock
    raise ActiveRecord::RecordNotFound unless @subject.is_a?(Campsite) && @actor

    @subject.with_lock do
      unless @subject.registered_by_id == @actor.id && !@subject.registered_by.deleted_at?
        raise ActiveRecord::RecordNotFound
      end

      # Provider updates lock the attempt before syncing the linked request.
      @subject.campsite_reimbursement&.attempts&.lock&.first
      yield
    end
  end

  def record_completed!(source:, sender_id:, method:, date:, notes: nil, reference: nil)
    sender = User.with_admin_role.find_by(id: sender_id) if sender_id.to_s.match?(/\A[1-9]\d{0,18}\z/)
    raise Unavailable, "Select a current admin who sent the reimbursement." unless sender
    unless CampsiteReimbursementAttempt::MANUAL_METHODS.key?(method)
      raise Unavailable, "Select who sent the reimbursement and how it was paid."
    end

    completed_on = Date.iso8601(date.to_s)
    today = source == "member_reported" ? PacificTime.date(Time.current) : Date.current
    raise Unavailable, "Enter a date on or before today." if completed_on > today
    raise Date::Error unless completed_on.year.positive? && completed_on.iso8601 == date.to_s

    ledger.attempts.create!(snapshot.merge(
      source: source, status: "succeeded", method: method,
      manual_sender: sender, manual_sender_name: sender.full_name, completed_at: completed_on.in_time_zone,
      manual_notes: notes.presence, manual_reference: reference.presence
    ))
  rescue Date::Error
    raise Unavailable, "Enter the date the reimbursement was paid."
  end

  def stale_recording?(record, version)
    version.blank? || version != record.manual_reimbursement_version
  end

  def ensure_available!
    ensure_finance_access!
    ensure_payment_open!
  end

  def ensure_payment_open!
    submission = if @subject.is_a?(ReimbursementRequest)
      raise Unavailable, "This request is now linked to a trip. Review the campsite instead." if @subject.campsite_id

      @subject
    else
      raise Unavailable, "Cancellation was requested for this campsite." if @subject.cancellation_requested?

      ReimbursementRequest.lock.find_by(campsite_id: @subject.id)
    end
    raise Unavailable, "This reimbursement request was denied." if submission&.denied? && submission.campsite_id?
    if submission && !submission.ready_for_payment?
      raise Unavailable, "Only pending club expenses can be reimbursed." if submission.club_expense?

      raise Unavailable, "A pending request with all fields confirmed is required for this reimbursement."
    end
    if @subject.registration_reimbursed? || @subject.reimbursement_attempt&.active? || @subject.reimbursement_attempt&.succeeded?
      raise Unavailable, "This expense is already reimbursed or has an unresolved payout."
    end
    submission
  end

  def ensure_finance_access!
    allowed = if @subject.is_a?(ReimbursementRequest)
      ReimbursementRequestPolicy.new(@actor, @subject).index?
    else
      TripPolicy.new(@actor, @subject.trip.reload).reimburse_campsites?
    end
    unless allowed
      raise Unavailable, "You do not have permission to send this reimbursement."
    end
  end

  def ledger
    @subject.campsite_reimbursement || @subject.create_campsite_reimbursement!
  end

  def club_expense?
    @subject.is_a?(ReimbursementRequest) && @subject.club_expense?
  end

  def snapshot
    recipient = @subject.registered_by
    {
      recipient: recipient, recipient_name: recipient&.full_name,
      initiated_by: @actor, initiator_name: @actor.full_name,
      amount_cents: @subject.registration_fee_cents
    }.merge(expense_details)
  end

  def expense_details
    if club_expense?
      return { expense_date: @subject.expense_date, expense_description: @subject.description, expense_paid_to: @subject.paid_to }
    end

    {
      trip_name: @subject.is_a?(ReimbursementRequest) ? "reservation starting #{@subject.arrival_date.to_fs(:long)}" : @subject.trip.name,
      site_label: [ @subject.campground.name, @subject.site_number.presence ].compact.join(" site ")
    }
  end

  def review_terms(destination)
    [
      @actor.id, @subject.to_global_id.to_s, @subject.registered_by.id, @subject.registration_fee_cents,
      @subject.updated_at.iso8601(6), destination.id, destination.updated_at.iso8601(6),
      @subject.reimbursement_attempt&.cache_key_with_version,
      PaypalPayoutsClient.environment, (@subject.review_version if @subject.is_a?(ReimbursementRequest))
    ]
  end

  def verifier
    Rails.application.message_verifier(:campsite_payout_review)
  end
end

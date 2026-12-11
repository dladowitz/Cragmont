class CampsiteReimbursementPayment
  class Unavailable < StandardError; end

  DESTINATION_UPDATE_MESSAGE = "The person listed under Registered by needs to update their reimbursement account."

  def initialize(campsite, actor)
    @campsite = campsite
    @actor = actor
  end

  def review
    ensure_available!
    raise Unavailable, "Automated payouts are unavailable." unless PaypalPayoutsClient.sending_enabled?
    raise Unavailable, "Enter a positive campsite fee first." unless @campsite.registration_fee_cents.positive?

    recipient = @campsite.registered_by
    raise Unavailable, "Set Registered by to the person who paid for the campsite." unless recipient

    destination = recipient.payout_destination
    raise Unavailable, "The person listed under Registered by must confirm a payout destination in Profile." unless destination&.confirmed_at
    raise Unavailable, DESTINATION_UPDATE_MESSAGE unless destination.recipient_type_supported?

    [ destination, verifier.generate(review_terms(destination), expires_in: 15.minutes) ]
  end

  def queue!(token)
    attempt = @campsite.with_lock do
      destination, = review
      destination.lock!
      unless verifier.verified(token.to_s) == review_terms(destination)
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
    @campsite.with_lock do
      ensure_finance_access!
      attempt = @campsite.reimbursement_attempt
      raise Unavailable, "There is no queued payout to cancel." unless attempt

      attempt.with_lock do
        unless attempt.status == "queued" && attempt.submitted_at.nil?
          raise Unavailable, "PayPal submission has already started. Check the payout status before sending again."
        end

        attempt.update!(status: "canceled")
      end
    end
  end

  def record_manual!(sender_id:, method:, date:, notes:, reference:)
    @campsite.with_lock do
      ensure_available!
      raise Unavailable, "Enter a positive campsite fee first." unless @campsite.registration_fee_cents.positive?

      sender = User.find_by(id: sender_id)
      unless sender && CampsiteReimbursementAttempt::MANUAL_METHODS.key?(method)
        raise Unavailable, "Select who sent the reimbursement and how it was paid."
      end

      completed_on = Date.iso8601(date.to_s)
      raise Unavailable, "Enter a date on or before today." if completed_on > Date.current

      ledger.attempts.create!(snapshot.merge(
        source: "manual", status: "succeeded", method: method,
        manual_sender: sender, manual_sender_name: sender.full_name, completed_at: completed_on.in_time_zone,
        manual_notes: notes.presence, manual_reference: reference.presence
      ))
    end
  rescue Date::Error
    raise Unavailable, "Enter the date the reimbursement was paid."
  end

  private

  def ensure_available!
    ensure_finance_access!
    if @campsite.registration_reimbursed? || @campsite.reimbursement_attempt&.active?
      raise Unavailable, "This campsite is already reimbursed or has an unresolved payout."
    end
  end

  def ensure_finance_access!
    unless TripPolicy.new(@actor, @campsite.trip.reload).reimburse_campsites?
      raise Unavailable, "You do not have permission to reimburse this campsite."
    end
  end

  def ledger
    @campsite.campsite_reimbursement || @campsite.create_campsite_reimbursement!
  end

  def snapshot
    recipient = @campsite.registered_by
    {
      recipient: recipient, recipient_name: recipient&.full_name,
      initiated_by: @actor, initiator_name: @actor.full_name,
      trip_name: @campsite.trip.name, site_label: "#{@campsite.campground.name} site #{@campsite.site_number}",
      amount_cents: @campsite.registration_fee_cents
    }
  end

  def review_terms(destination)
    [
      @actor.id, @campsite.id, @campsite.registered_by_id, @campsite.registration_fee_cents,
      @campsite.updated_at.iso8601(6), destination.id, destination.updated_at.iso8601(6),
      PaypalPayoutsClient.environment
    ]
  end

  def verifier
    Rails.application.message_verifier(:campsite_payout_review)
  end
end

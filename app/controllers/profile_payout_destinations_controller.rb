class ProfilePayoutDestinationsController < ApplicationController
  before_action :require_destination_login

  def edit
    load_destination
    @destination.identifier = nil if @legacy_venmo
  end

  def update
    previous = nil
    current_user.with_lock do
      load_destination
      previous = @destination.notification_settings if @destination.persisted?
      attributes = destination_params
      assign_destination(attributes)
      @destination.consent = attributes[:consent] == "1"
      if !@destination.consent
        @destination.errors.add(:consent, "Check the box to confirm your payout destination.")
      elsif @destination.errors.empty?
        @destination.confirmed_at = Time.current
        @destination.save
      end
    end
    if @destination.errors.any?
      render :edit, status: :unprocessable_entity
    else
      notify_change(previous, @destination.notification_settings) if @destination.saved_change_to_payout_details?
      redirect_to reimbursements_path, notice: "Your payout destination was confirmed."
    end
  end

  def destroy
    removed = current_user.with_lock { current_user.payout_destination&.destroy! }
    notify_change(removed.notification_settings, nil) if removed
    redirect_to reimbursements_path, notice: "Your payout destination was removed.", status: :see_other
  end

  private

  def load_destination
    @destination = current_user.payout_destination || current_user.build_payout_destination
    @legacy_venmo = @destination.wallet == "venmo" && @destination.recipient_type != "USER_HANDLE"
  end

  def assign_destination(attributes)
    @destination.assign_account(attributes, paypal_contacts: true)
    return unless @destination.wallet == "venmo"

    # Never reuse the previous email or phone as the new handle, including on a partial PATCH.
    @destination.venmo_recipient_type = "USER_HANDLE"
    requested_type = attributes[:venmo_recipient_type].presence
    if requested_type && requested_type != "USER_HANDLE"
      @destination.identifier = nil
      @destination.errors.add(:identifier, "Venmo requires a handle. #{PayoutDestination.handle_instruction("venmo")}")
    elsif @destination.errors.empty? && @destination.payout_details_changed? && PayoutDestination::US_PHONE.match?(@destination.identifier)
      @destination.errors.add(:identifier, "Use your Venmo handle instead of a phone number, for example, @#{PayoutDestination::HANDLE_EXAMPLE}.")
    end
  end

  def require_destination_login
    return if user_signed_in?

    redirect_to new_session_path(return_to: edit_profile_payout_destination_path),
      alert: "Please log in to manage your reimbursement account."
  end

  def destination_params
    params.require(:payout_destination).permit(:wallet, :identifier, :venmo_recipient_type, :paypal_recipient_type, :consent)
  end

  def notify_change(previous, current)
    PayoutMailer.destination_changed(current_user, previous, current).deliver_later if current_user.email.present?
  end
end

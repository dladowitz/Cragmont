class Admin::UserPayoutDestinationsController < Admin::BaseController
  before_action :set_user

  def edit
    load_destination
    @destination.identifier = nil if @legacy_paypal
  end

  def update
    previous = nil
    saved = @user.with_lock do
      load_destination
      previous = @destination.notification_settings if @destination.persisted?
      @destination.assign_account(destination_params)
      @destination.confirmed_at = Time.current if @destination.payout_details_changed?
      @destination.errors.empty? && @destination.save
    end

    if saved
      if @destination.saved_change_to_payout_details? && @user.email.present?
        PayoutMailer.destination_changed(@user, previous, @destination.notification_settings, admin: true).deliver_later
      end
      redirect_to financial_activity_admin_user_path(@user), notice: "Reimbursement account saved.", status: :see_other
    else
      render :edit, status: :unprocessable_entity
    end
  end

  def destroy
    removed = @user.with_lock { @user.payout_destination&.destroy! }
    if removed && @user.email.present?
      PayoutMailer.destination_changed(@user, removed.notification_settings, nil, admin: true).deliver_later
    end
    redirect_to financial_activity_admin_user_path(@user), notice: "Reimbursement account removed.", status: :see_other
  end

  private

  def set_user
    @user = User.find(params[:user_id])
    authorize @user, :manage_reimbursement_account?
  end

  def load_destination
    @destination = @user.payout_destination || @user.build_payout_destination
    @legacy_paypal = @destination.wallet == "paypal" && !@destination.paypal_me?
  end

  def destination_params
    params.require(:payout_destination).permit(:wallet, :identifier, :venmo_recipient_type, :paypal_recipient_type)
  end
end

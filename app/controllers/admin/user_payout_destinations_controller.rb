class Admin::UserPayoutDestinationsController < Admin::BaseController
  before_action :set_user

  def edit
    load_destination
  end

  def update
    saved = @user.with_lock do
      load_destination
      @destination.assign_attributes(destination_params)
      @destination.confirmed_at = Time.current if @destination.payout_details_changed?
      @destination.save
    end

    if saved
      if (@destination.saved_change_to_wallet? || @destination.saved_change_to_identifier? || @destination.saved_change_to_venmo_recipient_type?) && @user.email.present?
        PayoutMailer.reimbursement_account_updated(@user, @destination.wallet, @destination.ciphertext_for(:identifier)).deliver_later
      end
      redirect_to admin_user_path(@user), notice: "Reimbursement account saved.", status: :see_other
    else
      render :edit, status: :unprocessable_entity
    end
  end

  def destroy
    removed = @user.with_lock { @user.payout_destination&.destroy! }
    PayoutMailer.reimbursement_account_removed(@user).deliver_later if removed && @user.email.present?
    redirect_to admin_user_path(@user), notice: "Reimbursement account removed.", status: :see_other
  end

  private

  def set_user
    @user = User.find(params[:user_id])
    authorize @user, :manage_reimbursement_account?
  end

  def load_destination
    @destination = @user.payout_destination || @user.build_payout_destination
  end

  def destination_params
    params.require(:payout_destination).permit(:wallet, :identifier, :venmo_recipient_type)
  end
end

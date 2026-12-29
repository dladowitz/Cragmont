class ProfilesController < ApplicationController
  before_action :require_login

  def show
    @user = current_user
    @destination = @user.payout_destination
    @recent_help_requests = @user.help_requests.recent_first.limit(5)
    @latest_waiver = @user.waivers.signed.current_first.with_attached_document.first
  end

  def edit
    @user = current_user
  end

  def update
    @user = current_user

    saved = @user.with_lock do
      attributes = profile_params_for_update
      @preference = ProfileEmailGroupPreference.new(@user)
      next false unless @preference.prepare(params[:subscription_snapshot], params[:subscribed], attributes)

      @user.update(attributes)
    end

    if saved
      redirect_to profile_path, **@preference.sync_after_save
    else
      render :edit, status: :unprocessable_entity
    end
  end

  def destroy
    if params[:confirmation_text] != "Delete Me"
      redirect_to profile_path, alert: "Type Delete Me to confirm account deletion.", status: :see_other
      return
    end

    current_user.soft_delete!
    reset_session
    redirect_to root_path, notice: "Your account was deleted.", status: :see_other
  rescue ActiveRecord::RecordNotDestroyed, ActiveRecord::RecordInvalid
    redirect_to profile_path, alert: "Your account could not be deleted.", status: :see_other
  end

  private

  def profile_params
    params.require(:user).permit(:first_name, :last_name, :email, :phone, :password, :password_confirmation)
  end

  def profile_params_for_update
    profile_params.tap do |permitted_params|
      # Editing a name or password must not rewrite a stored contact number.
      permitted_params.delete(:phone) if permitted_params[:phone] == current_user.formatted_phone
      if permitted_params[:password].blank? && permitted_params[:password_confirmation].blank?
        permitted_params.delete(:password)
        permitted_params.delete(:password_confirmation)
      end
    end
  end
end

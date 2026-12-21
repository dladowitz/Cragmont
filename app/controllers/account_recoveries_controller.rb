class AccountRecoveriesController < ApplicationController
  include NewPasswordForm

  before_action :load_deleted_user, only: :edit

  def edit
    render "password_resets/edit"
  end

  def update
    User.transaction do
      load_deleted_user(User.deleted.lock)
      return if performed?
      return render "password_resets/edit", status: :unprocessable_entity unless password_params_valid?

      @user.restore!(password_reset_params)
    end
    redirect_to new_session_path, notice: "On belay! Your account is restored. Log in with your new password.", status: :see_other
  rescue ActiveRecord::RecordInvalid
    render "password_resets/edit", status: :unprocessable_entity
  end

  private

  def load_deleted_user(scope = User.deleted)
    @recovering = true
    @token = params[:token]
    @user = scope.find_by_token_for(:account_recovery, @token)
    return if @user

    redirect_to new_registration_path, alert: "This recovery link is no longer valid. Sign up again to get a new link."
  end
end

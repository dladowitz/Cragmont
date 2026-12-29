class RegistrationsController < ApplicationController
  def new
    @user = User.new
    @subscribe = CccGroupWriter.writes_enabled?
  end

  def create
    @user = User.new(registration_params)
    @subscribe = CccGroupWriter.writes_enabled? && params.dig(:user, :subscribe) == "1"
    @user.club_email_group_signup = "requested" if @subscribe && @user.email.present?
    @user.member = false
    @user.directory_membership_status = "pending" if @user.email.present?

    if @user.email.present? && (deleted_user = User.deleted.find_by(email: @user.email))
      PasswordResetMailer.with(user: deleted_user).recovery.deliver_now
      redirect_to new_session_path, notice: "Check your email for a link to restore your Cragmont account. It expires in one hour."
    elsif @user.save
      sign_in(@user)
      SignupMembershipJob.schedule(@user) if @user.directory_membership_status == "pending"
      redirect_to trips_path, notice: "Your account was created."
    else
      render :new, status: :unprocessable_entity
    end
  end

  private

  def registration_params
    params.require(:user).permit(:first_name, :last_name, :email, :phone, :password, :password_confirmation)
  end
end

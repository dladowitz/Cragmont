module NewPasswordForm
  private

  def password_reset_params
    params.fetch(:user, {}).permit(:password, :password_confirmation)
  end

  def password_params_valid?
    permitted_params = password_reset_params

    if permitted_params[:password].blank?
      @user.errors.add(:password, "can't be blank")
    end

    if permitted_params[:password_confirmation].blank?
      @user.errors.add(:password_confirmation, "can't be blank")
    elsif permitted_params[:password] != permitted_params[:password_confirmation]
      @user.errors.add(:password_confirmation, "doesn't match Password")
    end

    @user.errors.blank?
  end
end

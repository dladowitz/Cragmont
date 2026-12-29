class Admin::PaymentProvidersController < Admin::BaseController
  def individual
    authorize User, :individual_payment_settings?
    @users = User.order(:first_name, :last_name, :id).select(:id, :first_name, :last_name, :email)
    @participant = User.find(params[:user_id]) if params[:user_id].present?
  end

  def update_default
    change_provider(authorize(SiteSetting.current, :update_payment_provider?), admin_payment_settings_path)
  end

  def update_user
    authorize User, :manage_payment_provider?
    user = User.find(params[:user_id])
    path = if params[:individual] || !policy(user).show?
      admin_individual_payment_settings_path(user_id: user.id)
    else
      financial_activity_admin_user_path(user)
    end
    change_provider(user, path)
  end

  private

  def change_provider(target, path)
    provider = params.require(:payment_provider)
    provider = nil if target.is_a?(User) && provider == "default"
    return head :bad_request unless provider.nil? || PaymentProvider::LABELS.key?(provider)

    if provider == "paypal"
      mode = params[:paypal_card_mode]
      wallet = params.fetch(:paypal_wallet_enabled, "0")
      venmo = params.fetch(:paypal_venmo_enabled, "0")
      return head :bad_request unless [ wallet, venmo ].all? { |value| %w[0 1].include?(value) }
      return head :bad_request unless PaymentProvider::CARD_MODES.key?(mode)
      return head :bad_request if mode == "advanced" && !PaypalCheckoutClient.advanced_cards?
    end

    PaymentProviderChange.record!(target, provider, current_user, card_mode: mode,
      wallet_enabled: wallet == "1", venmo_enabled: venmo == "1")
    redirect_to path, notice: "On belay! Payment settings saved for new campsite signups.", status: :see_other
  end
end

class Admin::PaymentProvidersController < Admin::BaseController
  def update_default
    change_provider(authorize(SiteSetting.current, :update?), admin_payment_settings_path)
  end

  def update_user
    user = User.find(params[:user_id])
    authorize user, :manage_payment_provider?
    change_provider(user, admin_user_path(user))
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

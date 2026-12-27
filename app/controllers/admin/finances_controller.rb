class Admin::FinancesController < Admin::BaseController
  def payment_settings
    authorize SiteSetting, :payment_settings?
    @settings = SiteSetting.current if policy(SiteSetting).update_processing_fees?
  end

  def update_processing_fees
    settings = authorize(SiteSetting.current, :update_processing_fees?)
    fees = params.require(:site_setting).permit(:charge_member_processing_fee, :charge_non_member_processing_fee).to_h
    return head :bad_request unless fees.size == 2 && fees.values.all? { |value| %w[0 1].include?(value) }

    settings.update!(fees)
    redirect_to admin_payment_settings_path, notice: "Processing fees saved for new campsite signups.", status: :see_other
  end
end

class PaypalCheckoutsController < ApplicationController
  before_action :require_login
  before_action :load_payment

  def choose
    no_store
    @paypal_url = @payment.verified_checkout_url
    return if @payment.pending? && @payment.checkout_active? && !@payment.payment_link_expired? &&
      !@payment.paypal_capture_started_at && @paypal_url

    redirect_to trip_path(@signup.trip), notice: "Check your campsite payment status before continuing."
  end

  def show
    reconcile
    redirect_to result_path
  end

  def capture
    reconcile
    render json: { location: result_path }
  end

  private

  def load_payment
    token = params.require(:token)
    return head :bad_request unless token.is_a?(String) && PaypalClient::PROVIDER_ID.match?(token)

    @payment = CampsiteSignupPayment.paypal_source.find_by!(paypal_order_id: token)
    @signup = @payment.campsite_signup
    raise ActiveRecord::RecordNotFound unless @signup.user_id == current_user.id
  end

  def reconcile
    begin
      PaypalCheckout.new(@payment).sync!
    rescue PaypalClient::Error, PaypalCheckout::Unavailable
      PaypalCheckoutSyncJob.perform_later(@payment.id)
    end
    @payment.reload
    if @payment.pending?
      flash[:notice] = "PayPal payment is pending. Check back before trying again."
    elsif !@payment.paid?
      flash[:alert] = "PayPal checkout ended without a confirmed payment."
    end
  end

  def result_path
    trip_path(@signup.trip, checkout: ("success" if @payment.paid?), anchor: "campsite-#{@signup.campsite_id}")
  end
end

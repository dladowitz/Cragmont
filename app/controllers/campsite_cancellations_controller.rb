class CampsiteCancellationsController < ApplicationController
  before_action :load_cancellation

  rescue_from CampsiteCancellation::Unavailable do |error|
    @error = error.message
    render :show, status: :unprocessable_entity
  end

  rescue_from Stripe::StripeError, CampsiteRepayment::VerificationError do
    @error = "We couldn’t verify card checkout. Reopen this link to check payment status before trying again."
    render :show, status: :service_unavailable
  end

  def show
    # Preserve the original email/checkout return flow. A signed-in visit from
    # Campsite reservations is read-only, including when a card checkout is outstanding.
    @repayment.verify!(@cancellation.stripe_session_id) if !@member_site_id && @cancellation.stripe_session_id?
  end

  def update
    case params[:intent]
    when "confirm", "no_refund"
      @repayment.confirm!(no_refund: params[:intent] == "no_refund")
    when "verify"
      return head :bad_request unless @member_site_id

      @repayment.verify!(@cancellation.stripe_session_id)
    when "pay"
      @amount = params.permit(:amount)[:amount]
      # Do not put the emailed bearer token in Stripe's URLs or metadata.
      cookies.encrypted[return_cookie(@cancellation.id)] = {
        value: @token || @cancellation.generate_token_for(:holder), expires: 2.days.from_now, httponly: true, secure: request.ssl?, same_site: :lax,
        path: campsite_cancellation_path
      }
      checkout_url = @repayment.checkout!(@amount, campsite_cancellation_url(return_id: @cancellation.id))
      return redirect_to_checkout(checkout_url) if checkout_url
    else
      return head :bad_request
    end

    redirect_to @action_path, status: :see_other
  end

  private

  def redirect_to_checkout(url)
    # Keep the redirect pinned to Stripe, including when resuming a previous session.
    raise CampsiteRepayment::VerificationError unless url.start_with?("https://checkout.stripe.com/")

    redirect_to url, allow_other_host: true, status: :see_other
  end

  def return_cookie(id)
    "campsite_return_#{id}"
  end

  def load_cancellation
    no_store
    response.set_header("X-Robots-Tag", "noindex, nofollow")
    response.set_header("Referrer-Policy", "strict-origin")
    @member_site_id = request.path_parameters[:my_campsite_id]
    if @member_site_id
      return redirect_to new_session_path(return_to: my_campsite_cancellation_path(@member_site_id)) unless user_signed_in?

      @cancellation = CampsiteCancellation.where(holder: current_user, campsite: current_user.registered_campsites)
        .find_by(campsite_id: @member_site_id)
      @action_path = my_campsite_cancellation_path(@member_site_id)
    else
      @token = params.permit(:token)[:token]
      if request.get? && params[:return_id].to_s.match?(/\A[0-9]{1,19}\z/)
        @token = cookies.encrypted[return_cookie(params[:return_id])]
      end
      @cancellation = CampsiteCancellation.find_by_token_for(:holder, @token) if @token.present?
      @action_path = campsite_cancellation_path(token: @token)
    end
    unless @cancellation&.holder_available?
      render :invalid, status: :not_found
      return
    end
    @repayment = CampsiteRepayment.new(@cancellation)
  end
end

class CampsiteCancellationMailer < ApplicationMailer
  def request_cancellation
    @cancellation = params[:cancellation]
    return if @cancellation.settled? || @cancellation.payout_reversed? || !@cancellation.holder_available?

    site = @cancellation.campsite
    @reservation = "#{@cancellation.label} for #{site.trip.name} (#{site.arrival_date.to_fs(:long)} – #{site.checkout_date.to_fs(:long)})"
    @link = campsite_cancellation_url(token: @cancellation.generate_token_for(:holder))
    mail(to: @cancellation.holder.email, subject: "Cragmont campsite cancellation · #{@cancellation.label}")
  end
end

class CampsiteCancellationMailer < ApplicationMailer
  def request_cancellation
    @cancellation = params[:cancellation]
    return if @cancellation.settled? || @cancellation.payout_reversed? || !@cancellation.holder_available?

    @cancel_by = @cancellation.cancel_by_date.strftime("%B %-d, %Y")
    prepare_reservation
    mail(to: @cancellation.holder.email, subject: "Cragmont Campsite Cancellation Request")
  end

  def cancellation_reminder
    @cancellation = params[:cancellation]
    prepare_reservation
    mail(to: @cancellation.holder.email, subject: "Cragmont cancellation reminder · #{@cancellation.label}")
  end

  def repayment_reminder
    @cancellation = params[:cancellation]
    prepare_reservation
    mail(to: @cancellation.holder.email, subject: "Cragmont refund reminder · #{@cancellation.label}")
  end

  def confirmed(cancellation_id, subscription_id)
    subscription = ReimbursementSubscription.campsite_cancellation.find_by(id: subscription_id)
    return unless subscription && ReimbursementSubscription.eligible?(subscription.user, subscription.inbox)

    cancellation = CampsiteCancellation.find_by(id: cancellation_id)
    return unless cancellation&.confirmed_at?

    site = cancellation.campsite
    @holder = cancellation.holder&.full_name.presence || "The reservation holder"
    @reservation = "#{cancellation.label} for #{site.trip.name} (#{site.arrival_date.to_fs(:long)} – #{site.checkout_date.to_fs(:long)})"
    @url = admin_campsite_cancellations_url(trip_id: site.trip_id)
    mail(to: subscription.user.email, subject: "Campsite cancellation confirmed · #{cancellation.label}")
  end

  private

  def prepare_reservation
    site = @cancellation.campsite
    @reservation = "#{@cancellation.label} for #{site.trip.name} (#{site.arrival_date.to_fs(:long)} – #{site.checkout_date.to_fs(:long)})"
    @link = campsite_cancellation_url(token: @cancellation.generate_token_for(:holder))
  end
end

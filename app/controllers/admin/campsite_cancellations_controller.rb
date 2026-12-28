class Admin::CampsiteCancellationsController < Admin::BaseController
  before_action :authorize_cancellations
  before_action :load_trip, except: :index

  rescue_from CampsiteCancellation::Unavailable do |error|
    redirect_to admin_campsite_cancellations_path(trip_id: @trip.id), alert: error.message, status: :see_other
  end

  def index
    @trips = Trip.active.camping.where("trips.start_date > ?", PacificTime.date(Time.current))
      .where(id: Campsite.at_recreation_gov_campgrounds.select(:trip_id)).order(:start_date, :name)
    @trip_view = params[:trip_id].present? || params[:view] == "trip"
    return if @trip_view && params[:trip_id].blank?

    @cancellations = CampsiteCancellation.includes(:holder, :requested_by, :reviewed_by, :reimbursement_attempt, campsite: [ :trip, :campground ])
      .order(created_at: :desc)
    if params[:trip_id].present?
      load_trip
      @cancellations = @cancellations.where(campsite: @trip.campsites)
      if policy(@trip).request_campsite_cancellations?
        @sites = @trip.campsites.at_recreation_gov_campgrounds.preload(:campground, :registered_by, :reimbursement_request, :campsite_cancellation,
          campsite_signups: :campsite_signup_minors, campsite_reimbursement: :attempts).order(:arrival_date, :site_number)
      end
    end
    @settled, @outstanding = @cancellations.partition(&:settled?)
  end

  def create
    ids = params.permit(campsite_ids: []).fetch(:campsite_ids, []).map(&:to_s)
    record = CampsiteCancellation.request!(@trip, ids, current_user, versions: params.permit(versions: {})[:versions] || {})
    record.send_request
    finish("Cancellation requested for one campsite. An email was queued for the reservation holder.")
  end

  def resend
    record = cancellation
    raise CampsiteCancellation::Unavailable, "This cancellation is settled." if record.settled?
    record.send_request
    finish("A fresh link was queued for the reservation holder.")
  end

  def stop_reminders
    cancellation.stop_reminders!
    finish("Automatic reminders stopped for this campsite. The cancellation remains outstanding.")
  end

  def review
    authorize @trip, :reimburse_campsites?
    cancellation.review!(current_user)
    finish("No refund recorded. The cancellation is settled.")
  end

  private

  def authorize_cancellations
    authorize Trip, :view_campsite_cancellations?
    no_store
  end

  def load_trip
    @trip = Trip.find(params[:trip_id])
    authorize @trip, :follow_up_campsite_cancellations?
  end

  def cancellation
    CampsiteCancellation.where(campsite: @trip.campsites).find(params[:id])
  end

  def finish(message)
    redirect_to admin_campsite_cancellations_path(trip_id: @trip.id), notice: message, status: :see_other
  end
end

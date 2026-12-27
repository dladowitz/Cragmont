class Admin::ReimbursementRequestCampsitesController < Admin::BaseController
  before_action :load_submission

  def new
    @campsite = @submission.build_trip_campsite
    @campsite.assign_attributes(Campsite::NEW_FORM_CAPACITIES)
  end

  def create
    @submission.with_lock do
      next unless @submission.available_for_trip? && params[:version] == @submission.review_version

      authorize @submission, :review_reservation?
      @campsite = @submission.build_trip_campsite
      fields = campsite_params
      @campsite.assign_attributes(fields.except(:trip_id))
      @campsite.site_number = @campsite.site_number.to_s.strip
      trip = @submission.matching_trips.lock.find_by(id: fields[:trip_id])
      if trip
        authorize trip, :manage_campsites?
        @campsite.trip = trip
        @submission.add_campsite_to_trip(@campsite, created_by: current_user)
      else
        @campsite.errors.add(:trip, "must be a published or draft camping trip covering the reservation dates.")
      end
    end

    if @campsite.nil?
      redirect_to @return_path, alert: "This request changed or is no longer available. Review it again before adding a campsite.", status: :see_other
    elsif @campsite.persisted?
      redirect_to admin_trip_path(@campsite.trip, anchor: "admin-campsite-#{@campsite.id}"),
        notice: "Campsite added to the trip.", status: :see_other
    else
      render :new, status: :unprocessable_entity
    end
  end

  private

  def load_submission
    authorize ReimbursementRequest, :campsite_review?
    @submission = ReimbursementRequest.with_attached_receipts.find(params[:reimbursement_request_id])
    @filters = params.slice(:status, :page).permit(:status, :page)
    @return_path = admin_campsite_reviews_path(@filters)
    unless @submission.available_for_trip?
      return redirect_to @return_path, alert: "This request is no longer available to add.", status: :see_other
    end

    authorize @submission, :review_reservation?
    @trips = @submission.matching_trips.select { |trip| policy(trip).manage_campsites? }
  end

  def campsite_params
    params.require(:campsite).permit(:trip_id, :site_number, :participant_capacity, :car_capacity, :notes)
  end
end

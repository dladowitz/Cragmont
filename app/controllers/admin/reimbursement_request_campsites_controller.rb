class Admin::ReimbursementRequestCampsitesController < Admin::BaseController
  before_action :load_submission

  def new
    @campsite = @submission.build_trip_campsite
  end

  def create
    @submission.with_lock do
      next unless @submission.available_for_trip?

      @campsite = @submission.build_trip_campsite
      fields = campsite_params
      @campsite.assign_attributes(fields.except(:trip_id))
      @campsite.site_number = @campsite.site_number.to_s.strip
      trip = @submission.matching_trips.lock.find_by(id: fields[:trip_id])
      if trip
        authorize trip, :manage_campsites?
        @campsite.trip = trip
        save_campsite
      else
        @campsite.errors.add(:trip, "must be a published or draft camping trip covering the reservation dates.")
      end
    end

    if @campsite.nil?
      redirect_to @return_path, alert: "This request is no longer available to add.", status: :see_other
    elsif @campsite.persisted?
      redirect_to admin_trip_path(@campsite.trip, anchor: "admin-campsite-#{@campsite.id}"),
        notice: "Campsite added. The reimbursement request is still #{@submission.status}.", status: :see_other
    else
      render :new, status: :unprocessable_entity
    end
  end

  private

  def load_submission
    authorize ReimbursementRequest, :add_campsite?
    @submission = ReimbursementRequest.find(params[:reimbursement_request_id])
    @filters = params.slice(:status, :page).permit(:status, :page)
    @return_path = admin_reimbursement_requests_path(@filters)
    unless @submission.available_for_trip?
      return redirect_to @return_path, alert: "This request is no longer available to add.", status: :see_other
    end

    @trips = @submission.matching_trips.select { |trip| policy(trip).manage_campsites? }
  end

  def campsite_params
    params.require(:campsite).permit(:trip_id, :site_number, :participant_capacity, :car_capacity, :notes)
  end

  def save_campsite
    if !@submission.confirmed?
      @campsite.errors.add(:base, "Confirm every request field before adding the campsite.")
    elsif @campsite.overlapping_reservation?
      @campsite.errors.add(:base, "This campsite is already on the trip for those dates.")
    elsif @campsite.save
      @submission.campsite_reimbursement&.update!(reimbursement_request: nil, campsite: @campsite)
      @submission.update!(campsite: @campsite, campsite_created_by: current_user)
    end
  end
end

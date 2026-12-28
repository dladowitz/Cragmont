class Admin::TripsController < Admin::BaseController
  TRIP_FILTER_STATUSES = (Trip::STATUSES + [ "deleted" ]).freeze
  DEFAULT_TRIP_FILTER_STATUSES = %w[draft published].freeze

  before_action :set_trip, only: %i[show edit update destroy restore]
  before_action :ensure_trip_not_deleted, only: %i[edit update destroy]
  before_action :set_users, only: %i[show new create edit update]
  before_action :set_partner_companies, only: %i[new create edit update]
  before_action :set_trip_reimbursement, only: %i[new create], if: -> { params.key?(:reimbursement_request_id) }

  def index
    authorize Trip
    @selected_statuses = selected_trip_statuses
    trips_scope = filtered_trips_scope(policy_scope(Trip))
    @trips = trips_scope.includes(:campsite_coordinator, :partner_company, :class_signups, { campsite_signups: :campsite_signup_minors }, campsites: [ :campground, :campsite_cancellation ]).order(start_date: :asc, name: :asc)
  end

  def show
    authorize @trip
    if @trip.uses_day_trip_signups?
      @campsites = []
      @waitlisted_signups = []
      @day_trip_signups = @trip.day_trip_signups.confirmed.primary.includes(:user, :day_trip_signup_minors, guest_signups: :user).order(:created_at)
      @day_trip_waitlisted_signups = @trip.day_trip_signups.waitlisted.primary.includes(:user, :day_trip_signup_minors, guest_signups: :user).order(:created_at)
      @class_signups = []
    elsif @trip.class_trip?
      @campsites = []
      @waitlisted_signups = []
      @day_trip_signups = []
      @day_trip_waitlisted_signups = []
      @class_signups = @trip.class_signups.confirmed.includes(:user).order(:created_at)
    else
      @campsites = @trip.campsites
        .includes(
          :campground,
          :reimbursement_request,
          { campsite_cancellation: { fee_request: { campsite_reimbursement: :attempts } } },
          { registered_by: :payout_destination },
          { campsite_reimbursement: :attempts },
          :registration_reimbursed_by,
          :registration_reimbursement_recorded_by,
          { parking_spots: { assigned_campsite_signup: [ :user, { campsite: :campground } ] } },
          campsite_signups: [ { payments: { refunds: :refunded_by } }, :user, :campsite_signup_minors, { guest_of_signup: :user } ]
        )
        .order(:arrival_date, :site_number)
      @parking_assignment_signups = @trip.campsite_signups.confirmed.includes(:user, campsite: :campground).order(:created_at)
      @waitlisted_signups = @trip.waitlisted_signups
      @day_trip_signups = []
      @day_trip_waitlisted_signups = []
      @class_signups = []
    end
    @trip_participant_user_ids = if @trip.uses_day_trip_signups?
      @trip.day_trip_signups.active.distinct.pluck(:user_id)
    elsif @trip.class_trip?
      @trip.class_signups.active.distinct.pluck(:user_id)
    else
      @trip.campsite_signups.active.distinct.pluck(:user_id)
    end
    @participant_link_signup = participant_link_signup
    @parking_assignment_signups ||= []
    unless @trip.class_trip?
      @trip_readiness_checklist = TripReadinessChecklist.new(@trip, show_reimbursements: policy(@trip).view_campsite_reimbursements?)
      @trip_readiness_categories = @trip_readiness_checklist.readiness_categories
    end
    unless @trip.single_day_event?
      @trip_payment_requests = @trip.trip_payment_requests.order(created_at: :desc)
      @trip_payment_request = trip_payment_request
      @trip_details_email = @trip.trip_details_email
      @trip_revenue_summary = TripRevenueSummary.call(@trip)
      @reimbursable_campsites = @campsites.select(&:reimbursable_registration?)
      @reimbursed_campsites_count = @reimbursable_campsites.count(&:registration_reimbursed?)
      @trip_expense_refunds = CampsiteSignupPaymentRefund.trip_expense_refund_type
        .joins(campsite_signup_payment: :campsite_signup)
        .where(campsite_signups: { trip_id: @trip.id })
        .includes(:refunded_by, campsite_signup_payment: { campsite_signup: :user })
        .order(refunded_at: :desc, created_at: :desc)
    else
      @trip_payment_requests = []
      @trip_expense_refunds = []
      @reimbursable_campsites = []
      @reimbursed_campsites_count = 0
    end
  end

  def new
    if @submission
      return unless reimbursement_needs_trip?

      campground = @submission.campground
      @trip = Trip.new(trip_type: "camping", cost_cents: 0,
        name: campground&.name, location: campground&.location,
        start_date: @submission.arrival_date, end_date: @submission.checkout_date)
      @campsite = @submission.build_trip_campsite
      @campsite.assign_attributes(Campsite::NEW_FORM_CAPACITIES)
      return
    end

    authorize Trip
    return redirect_to admin_trips_path(new_trip: 1) unless Trip::TRIP_TYPES.include?(params[:trip_type])

    @trip = Trip.new(trip_type: params[:trip_type], cost_cents: 0)
  end

  def edit
    authorize @trip
  end

  def create
    return create_trip_with_campsite if @submission

    authorize Trip
    fields = trip_params
    if fields.key?(:trip_type) && !Trip::TRIP_TYPES.include?(fields[:trip_type])
      return redirect_to admin_trips_path(new_trip: 1), alert: "Choose a valid trip type.", status: :see_other
    end
    @trip = Trip.new(fields)
    @gym_meetup_schedule = GymMeetupSchedule.new(gym_meetup_schedule_params.merge(trip: @trip))

    if params[:preview_meetups].present?
      schedule_valid = @gym_meetup_schedule.valid?
      @preview_dates = @gym_meetup_schedule.dates if schedule_valid
      render :new, status: @preview_dates ? :ok : :unprocessable_entity
      return
    end

    if @gym_meetup_schedule.save
      count = @gym_meetup_schedule.created_trips.size
      notice = @gym_meetup_schedule.repeating? ? "On belay! #{count} gym meetups were created. Each date has its own participants and can be edited separately." : "Trip was created."
      redirect_to admin_trip_path(@trip), notice: notice
    else
      render :new, status: :unprocessable_entity
    end
  end

  def update
    authorize @trip

    if @trip.update(trip_params)
      redirect_to admin_trip_path(@trip), notice: "Trip was updated."
    else
      render :edit, status: :unprocessable_entity
    end
  end

  def destroy
    authorize @trip

    if @trip.delete_blocked_by_participants?
      redirect_to edit_admin_trip_path(@trip), alert: "Cannot delete a trip with participants signed up", status: :see_other
      return
    end

    @trip.soft_delete!
    redirect_to admin_trips_path, notice: "Trip was deleted. Transaction history is still on belay.", status: :see_other
  end

  def restore
    authorize @trip

    @trip.restore!
    redirect_to admin_trip_path(@trip), notice: "On belay! Trip was restored.", status: :see_other
  end

  private

  def set_trip_reimbursement
    authorize Trip, :create?
    authorize ReimbursementRequest, :campsite_review?
    @submission = ReimbursementRequest.find(params[:reimbursement_request_id])
    @filters = params.slice(:status, :page).permit(:status, :page)
    @return_path = admin_campsite_reviews_path(@filters)
  end

  def reimbursement_needs_trip?
    unless @submission.available_for_trip? && @submission.confirmed? && params[:version] == @submission.review_version
      redirect_to @return_path, alert: "This request changed or is no longer available. Review it again before creating a trip.", status: :see_other
      return false
    end
    authorize @submission, :review_reservation?
    true
  end

  def create_trip_with_campsite
    fields = trip_params
    unless fields[:trip_type] == "camping" && ReimbursementRequest::TRIP_STATUSES.include?(fields[:status])
      return redirect_to @return_path, alert: "Choose a draft or published camping trip for this reservation.", status: :see_other
    end

    @trip = Trip.new(fields)
    authorize @trip, :manage_campsites?
    @submission.with_lock(requires_new: true) do
      next unless reimbursement_needs_trip?

      @campsite = @submission.build_trip_campsite
      editable = %i[participant_capacity car_capacity notes]
      editable << :site_number if @submission.campsite_number.blank?
      @campsite.assign_attributes(params.fetch(:campsite, {}).permit(*editable))
      @campsite.site_number = @campsite.site_number.to_s.strip
      next unless @trip.save

      @campsite.trip = @trip
      raise ActiveRecord::Rollback unless @submission.add_campsite_to_trip(@campsite, created_by: current_user)
    end
    return if performed?

    if @campsite.persisted?
      redirect_to admin_trip_path(@trip, anchor: "admin-campsite-#{@campsite.id}"),
        notice: "Trip created and campsite added.", status: :see_other
    else
      render :new, status: :unprocessable_entity
    end
  end

  def set_trip
    @trip = Trip.find(params[:id])
  end

  def participant_link_signup
    return if params[:participant_link_signup].blank?

    signup = CampsiteSignup.includes(:user, :campsite).find_signed(params[:participant_link_signup], purpose: :admin_participant_link)
    return if signup.blank? || signup.trip_id != @trip.id || signup.campsite.blank?

    signup
  end

  def trip_payment_request
    return if params[:payment_request].blank?

    payment_request = TripPaymentRequest.find_signed(params[:payment_request], purpose: :admin_trip_payment_request)
    return if payment_request.blank? || payment_request.trip_id != @trip.id

    payment_request
  end

  def ensure_trip_not_deleted
    return unless @trip.deleted?

    redirect_to admin_trip_path(@trip), alert: "Restore this trip before making changes.", status: :see_other
  end

  def trip_params
    params.require(:trip).permit(policy(@trip || Trip).permitted_attributes)
  end

  def gym_meetup_schedule_params
    return {} unless params.key?(:gym_meetup_schedule)

    params.expect(gym_meetup_schedule: [ :frequency, :ends_on ])
  end

  def set_users
    @users = User.order(:first_name, :last_name)
  end

  def set_partner_companies
    @partner_companies = PartnerCompany.order(:name)
  end

  def selected_trip_statuses
    return [ "deleted" ] if params[:filter] == "deleted"
    return DEFAULT_TRIP_FILTER_STATUSES unless params[:filters].present?

    Array(params[:status]).select { |status| status.in?(TRIP_FILTER_STATUSES) }
  end

  def filtered_trips_scope(base_scope)
    active_statuses = @selected_statuses & Trip::STATUSES
    trips_scope = base_scope.none
    trips_scope = trips_scope.or(base_scope.active.where(status: active_statuses)) if active_statuses.any?
    trips_scope = trips_scope.or(base_scope.deleted) if @selected_statuses.include?("deleted")
    trips_scope
  end
end

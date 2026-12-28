class Admin::CampsitesController < Admin::BaseController
  before_action :set_trip
  before_action :ensure_trip_not_deleted
  before_action :set_campsite, except: %i[new create]
  before_action :prevent_reopening, only: %i[enable_direct_signups enable_waitlist_mode]
  before_action :set_campgrounds, only: %i[new create edit update]
  before_action :set_users, only: %i[new create edit update]

  def new
    authorize @trip, :manage_campsites?
    @campsite = @trip.campsites.new(Campsite::NEW_FORM_CAPACITIES)
  end

  def edit
    authorize @trip, :manage_campsites?
  end

  def create
    authorize @trip, :manage_campsites?
    @campsite = @trip.campsites.new(campsite_params)

    if @campsite.save
      redirect_to admin_trip_path(@trip), notice: "Campsite was added."
    else
      render :new, status: :unprocessable_entity
    end
  end

  def update
    authorize @trip, :manage_campsites?

    if @campsite.update(campsite_params)
      redirect_to admin_trip_path(@trip), notice: "Campsite was updated."
    else
      render :edit, status: :unprocessable_entity
    end
  end

  def destroy
    authorize @trip, :manage_campsites?

    if @campsite.with_lock { @campsite.destroy }
      redirect_to admin_trip_path(@trip), notice: "Campsite was deleted.", status: :see_other
    else
      redirect_to admin_trip_path(@trip), alert: @campsite.errors.full_messages.to_sentence, status: :see_other
    end
  end

  def enable_direct_signups
    authorize @trip, :manage_campsites?
    @campsite.enable_direct_signups_until_full!

    redirect_to campsite_redirect_path,
      notice: "On belay! Direct signup will be open for #{campsite_name} until it fills again."
  rescue ActiveRecord::RecordInvalid
    redirect_to campsite_redirect_path,
      alert: "Wow, that was a whipper. #{@campsite.errors.full_messages.to_sentence}",
      status: :see_other
  end

  def enable_waitlist_mode
    authorize @trip, :manage_campsites?
    @campsite.enable_waitlist_mode!

    redirect_to campsite_redirect_path,
      notice: "On belay! #{campsite_name} is using the waitlist."
  rescue ActiveRecord::RecordInvalid
    redirect_to campsite_redirect_path,
      alert: "Wow, that was a whipper. #{@campsite.errors.full_messages.to_sentence}",
      status: :see_other
  end

  def record_registration_reimbursement
    authorize @trip, :reimburse_campsites?
    reimbursement = registration_reimbursement_params
    reimbursement_payment.record_manual!(
      sender_id: reimbursement[:registration_reimbursed_by_id], method: reimbursement[:registration_reimbursement_method],
      date: reimbursement[:registration_reimbursed_at], notes: reimbursement[:registration_reimbursement_notes],
      reference: reimbursement[:manual_reference], version: params[:manual_version]
    )
    redirect_to registration_reimbursement_redirect_path, notice: "On belay! Campsite reimbursement was recorded.", status: :see_other
  rescue CampsiteReimbursementPayment::Unavailable, ActiveRecord::RecordInvalid => error
    if request.format.turbo_stream? && params[:manual_version].present? && @campsite.reload.manual_reimbursement_version == params[:manual_version]
      render turbo_stream: turbo_stream.replace(helpers.dom_id(@campsite, :manual_reimbursement),
        partial: "admin/shared/campsite_reimbursement_form", locals: { campsite: @campsite, trip: @trip,
          error: error.message, values: reimbursement, reimbursement_filters: selected_reimbursement_filters,
          return_to: params[:return_to].presence_in(%w[campsite_reimbursements reimbursement_requests]) }),
        status: :unprocessable_entity
    else
      redirect_to registration_reimbursement_redirect_path, alert: "Wow, that was a whipper. #{error.message}", status: :see_other
    end
  end

  def review_registration_payout
    authorize @trip, :reimburse_campsites?
    @destination, @payout_review_token = reimbursement_payment.review
    @return_path = registration_reimbursement_redirect_path
  rescue CampsiteReimbursementPayment::Unavailable => error
    redirect_to registration_reimbursement_redirect_path, alert: error.message, status: :see_other
  end

  def send_registration_payout
    authorize @trip, :reimburse_campsites?
    attempt = reimbursement_payment.queue!(params[:payout_review_token])
    notice = attempt.paypal_environment == "sandbox" ? "Sandbox test payout queued." : "Payout queued. PayPal will confirm when the member is paid."
    redirect_to registration_reimbursement_redirect_path, notice: notice, status: :see_other
  rescue CampsiteReimbursementPayment::Unavailable => error
    redirect_to registration_reimbursement_redirect_path, alert: error.message, status: :see_other
  end

  def registration_reimbursement_history
    authorize @trip, :reimburse_campsites?
    return redirect_to registration_reimbursement_redirect_path unless turbo_frame_request?

    no_store
    @attempts = @campsite.campsite_reimbursement&.attempts.to_a
  end

  def cancel_registration_payout
    authorize @trip, :reimburse_campsites?
    reimbursement_payment.cancel_queued!
    redirect_to registration_reimbursement_redirect_path, notice: "The queued payout was canceled.", status: :see_other
  rescue CampsiteReimbursementPayment::Unavailable => error
    redirect_to registration_reimbursement_redirect_path, alert: error.message, status: :see_other
  end

  private

  def prevent_reopening
    return unless @campsite.cancellation_requested?

    redirect_to campsite_redirect_path, alert: "This campsite is closed for cancellation.", status: :see_other
  end

  def reimbursement_payment
    CampsiteReimbursementPayment.new(@campsite, current_user)
  end

  def set_trip
    @trip = Trip.find(params[:trip_id])
  end

  def ensure_trip_not_deleted
    return unless @trip.deleted?

    redirect_to admin_trip_path(@trip), alert: "Restore this trip before making changes.", status: :see_other
  end

  def set_campsite
    @campsite = @trip.campsites.find(params[:id])
  end

  def set_campgrounds
    @campgrounds = Campground.order(:name)
  end

  def set_users
    @users = User.order(:first_name, :last_name)
  end

  def campsite_params
    params.require(:campsite).permit(
      :campground_id,
      :registered_by_id,
      :registration_fee,
      :registration_number,
      :site_number,
      :campsite_url,
      :arrival_date,
      :checkout_date,
      :participant_capacity,
      :car_capacity,
      :notes
    )
  end

  def registration_reimbursement_params
    params.require(:campsite).permit(
      :registration_reimbursed_at,
      :registration_reimbursed_by_id,
      :registration_reimbursement_method,
      :registration_reimbursement_notes,
      :manual_reference
    )
  end

  def registration_reimbursement_redirect_path
    if params[:return_to] == "reimbursement_requests"
      return admin_reimbursement_requests_path(params.permit(:status, :page))
    end

    return admin_trip_path(@trip) unless params[:return_to] == "campsite_reimbursements"

    admin_campsite_reimbursements_path(
      filters: "1",
      reimbursement_status: selected_reimbursement_filters
    )
  end

  def campsite_redirect_path
    admin_trip_path(@trip, anchor: "admin-campsite-#{@campsite.id}")
  end

  def campsite_name
    "#{@campsite.campground.name} site #{@campsite.site_number}"
  end

  def selected_reimbursement_filters
    Array(params[:reimbursement_status]).flat_map { |status| status.to_s.split(",") }.select do |status|
      status.in?(Admin::CampsiteReimbursementsController::REIMBURSEMENT_FILTERS)
    end
  end
end

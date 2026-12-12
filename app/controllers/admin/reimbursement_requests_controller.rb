class Admin::ReimbursementRequestsController < Admin::BaseController
  PER_PAGE = 50
  FILTERS = (ReimbursementRequest::STATUSES + [ "all" ]).freeze

  before_action { authorize ReimbursementRequest, :index? }

  def index
    @filters = FILTERS
    @status = params[:status].presence_in(FILTERS) || "pending"
    requests = ReimbursementRequest.all
    requests = requests.where(status: @status) unless @status == "all"

    @total_requests = requests.count
    @total_pages = [ @total_requests.fdiv(PER_PAGE).ceil, 1 ].max
    @current_page = params[:page].to_s.to_i.clamp(1, @total_pages)
    @can_add_campsite = policy(ReimbursementRequest).add_campsite?
    @requests = requests.includes(:campground, :denied_by, user: :payout_destination, campsite_reimbursement: :attempts,
      campsite: [ :trip, :campground, :registration_reimbursed_by, :registration_reimbursement_recorded_by, { registered_by: :payout_destination }, { campsite_reimbursement: :attempts } ])
      .order(created_at: :desc, id: :desc)
      .offset((@current_page - 1) * PER_PAGE).limit(PER_PAGE)
  end

  def deny
    @submission = ReimbursementRequest.find(params[:id])
    saved = @submission.with_lock do
      next unless @submission.deniable? && params[:version] == @submission.review_version

      @submission.update(status: :denied, denied_by: current_user, denied_at: Time.current,
        denial_reason: params.permit(:denial_reason)[:denial_reason])
    end

    if saved
      redirect_to admin_reimbursement_requests_path(filters), notice: "Reimbursement denied.", status: :see_other
    elsif @submission.errors.any?
      @submission.restore_attributes(%i[status denied_by_id denied_at])
      @show_denial = true
      prepare_review
      render :edit, status: :unprocessable_entity
    else
      redirect_to edit_admin_reimbursement_request_path(@submission, filters),
        alert: "This request changed. Review its current status before denying it.", status: :see_other
    end
  end

  def review_payout
    @campsite = ReimbursementRequest.find(params[:id])
    @destination, @payout_review_token = CampsiteReimbursementPayment.new(@campsite, current_user).review
    @return_path = admin_reimbursement_requests_path(filters)
    @send_path = send_payout_admin_reimbursement_request_path(@campsite, filters)
    render "admin/campsites/review_registration_payout"
  rescue CampsiteReimbursementPayment::Unavailable => error
    redirect_to admin_reimbursement_requests_path(filters), alert: error.message, status: :see_other
  end

  def send_payout
    submission = ReimbursementRequest.find(params[:id])
    attempt = CampsiteReimbursementPayment.new(submission, current_user).queue!(params[:payout_review_token])
    notice = attempt.paypal_environment == "sandbox" ? "Sandbox test payout queued." : "Payout queued. PayPal will confirm when the member is paid."
    redirect_to admin_reimbursement_requests_path(filters), notice: notice, status: :see_other
  rescue CampsiteReimbursementPayment::Unavailable => error
    redirect_to admin_reimbursement_requests_path(filters), alert: error.message, status: :see_other
  end

  def payout_history
    @campsite = ReimbursementRequest.find(params[:id])
    @attempts = @campsite.campsite_reimbursement&.attempts.to_a
    return redirect_to admin_reimbursement_requests_path(filters) unless turbo_frame_request? && @attempts.any?

    no_store
    render "admin/campsites/registration_reimbursement_history"
  end

  def edit
    @submission = ReimbursementRequest.find(params[:id])
    prepare_review
  end

  def update
    @submission = ReimbursementRequest.find(params[:id])
    saved = @submission.with_lock do
      next unless @submission.reviewable? && params[:version] == @submission.review_version

      attributes = params.fetch(:reimbursement_request, {}).permit(*ReimbursementRequest::CORRECTIONS)
      review_changes = params.fetch(:review_changes, {}).permit(*ReimbursementRequest::REVIEW_FIELDS).to_h
      @submission.correct_details(attributes, review_changes, current_user)
    end

    if saved
      redirect_to admin_reimbursement_requests_path(filters), notice: "Campsite review saved.", status: :see_other
    elsif !@submission.reviewable?
      redirect_to edit_admin_reimbursement_request_path(@submission, filters),
        alert: "This request is read-only. No changes were saved.", status: :see_other
    elsif @submission.errors.any?
      prepare_review
      render :edit, status: :unprocessable_entity
    else
      redirect_to edit_admin_reimbursement_request_path(@submission, filters),
        alert: "The request changed. Review the latest details before editing.", status: :see_other
    end
  end

  def receipt
    submission = ReimbursementRequest.find(params[:id])
    image = submission.receipts_attachments.find(params[:attachment_id])
    send_data image.download, type: image.content_type, filename: image.filename.to_s, disposition: :inline
  end

  private

  def filters
    params.permit(:page, :status)
  end

  def prepare_review
    @filters = filters
    @campgrounds = Campground.order(:name)
    @version = @submission.errors.any? ? params[:version] : @submission.review_version
    @reviewable = @submission.reviewable?
  end
end

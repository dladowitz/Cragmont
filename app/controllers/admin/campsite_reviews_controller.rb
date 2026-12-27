class Admin::CampsiteReviewsController < Admin::BaseController
  include ReimbursementReceipts

  FILTERS = %w[all needs_review needs_trip].freeze
  PER_PAGE = 50

  before_action { authorize ReimbursementRequest, :campsite_review? }
  before_action :load_reservation, except: :index

  def index
    @status = params[:status].presence_in(FILTERS) || "all"
    work = policy_scope(ReimbursementRequest, policy_scope_class: ReimbursementRequestPolicy::CampsiteReviewScope)
    work = work.confirmed_reservations if @status == "needs_trip"
    work = work.where.not(id: ReimbursementRequest.confirmed_reservations.select(:id)) if @status == "needs_review"

    @total_requests = work.count
    @total_pages = [ @total_requests.fdiv(PER_PAGE).ceil, 1 ].max
    @current_page = params[:page].to_s.to_i.clamp(1, @total_pages)
    @requests = work.includes(:campground, :user, campsite_reimbursement: :attempts)
      .order(:arrival_date, :id).offset((@current_page - 1) * PER_PAGE).limit(PER_PAGE)
  end

  def edit
    prepare_review
  end

  def update
    saved = @submission.with_lock do
      authorize @submission, :review_reservation?
      next unless @submission.reviewable? && params[:version] == @submission.review_version

      attributes = params.fetch(:reimbursement_request, {}).permit(*@submission.correction_fields)
      review_changes = params.fetch(:review_changes, {}).permit(*@submission.review_fields).to_h
      result = @submission.correct_details(attributes, review_changes, current_user)
      # A date correction must still fall within a coordinator's assigned trips.
      authorize @submission, :review_reservation? if result
      result
    end

    if saved
      if @awaiting_confirmation && @submission.saved_change_to_finance_review_started_at?
        ReimbursementSubscription.notify(@submission)
      end
      notice = if @awaiting_confirmation && @submission.confirmed?
        "Campsite review saved. The request is ready for reimbursement in Finance."
      else
        "Campsite review saved."
      end
      redirect_to admin_campsite_reviews_path(filters), notice: notice, status: :see_other
    elsif @submission.errors.any?
      # Denial must describe the saved reservation, even after an invalid correction.
      @saved_reservation = ReimbursementRequest.find(@submission.id)
      prepare_review
      render :edit, status: :unprocessable_entity
    else
      redirect_to admin_campsite_reviews_path(filters), alert: "This reservation changed or is locked. No changes were saved.", status: :see_other
    end
  end

  def deny
    authorize @submission, :deny_reservation?
    saved = @submission.deny_reimbursement(reviewer: current_user, reason: params.permit(:denial_reason)[:denial_reason],
      version: params[:version])
    if saved
      redirect_to admin_campsite_reviews_path(filters), notice: "Reimbursement denied.", status: :see_other
    elsif @submission.errors.any?
      @submission.restore_attributes(%i[status denied_by_id denied_at])
      @show_denial = true
      prepare_review
      render :edit, status: :unprocessable_entity
    else
      redirect_to admin_campsite_reviews_path(filters), alert: "This reservation changed. Review it again before denying it.", status: :see_other
    end
  end

  def receipt
    send_receipt @submission
  end

  private

  def filters
    params.permit(:status, :page)
  end

  def load_reservation
    @submission = ReimbursementRequest.find(params[:id])
    authorize @submission, :review_reservation?
    @awaiting_confirmation = @submission.pending? && !@submission.confirmed?
  end

  def prepare_review
    @filters = filters
    @receipts = @submission.receipts_attachments.to_a
    @campgrounds = Campground.order(:name)
    @version = @submission.errors.any? ? params[:version] : @submission.review_version
    @reviewable = @submission.reviewable?
  end
end

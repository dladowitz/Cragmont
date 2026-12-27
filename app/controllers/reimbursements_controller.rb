class ReimbursementsController < ApplicationController
  include ReimbursementReceipts

  before_action :require_reimbursement_login

  def index
    @destination = current_user.payout_destination
    @status = params[:status].presence_in(ReimbursementRequest::STATUSES) || "all"
    submissions = current_user.reimbursement_requests
    submissions = submissions.where(status: @status) unless @status == "all"
    @requests_by_status = submissions.includes(:campground, receipts_attachments: :blob)
      .order(created_at: :desc, id: :desc).group_by(&:status)
  end

  def requests
    redirect_to reimbursements_path
  end

  def receipt
    send_receipt current_user.reimbursement_requests.find(params[:id])
  end

  def new
    return render :choose unless params[:request_type]

    build_request(params[:request_type])
  end

  def create
    fields = params.require(:reimbursement_request)
    # Previously opened campsite forms do not send a type.
    build_request(fields.fetch(:request_type, "campsite_registration"))
    return if performed?

    @request.assign_attributes(fields.permit(:submission_key, *@request.correction_fields, receipt_uploads: []))
    @uploads_submitted = @request.receipts.attached?
    if @request.save
      ReimbursementSubscription.notify(@request)
      notice = @request.club_expense? ? "On belay! Your club expense was submitted for review." : "Your campsite reimbursement request was submitted."
      redirect_to reimbursements_path, notice: notice, status: :see_other
    else
      render_form_errors(:new)
    end
  rescue ActiveRecord::RecordNotUnique
    # The first POST may have committed even though its redirect never reached the browser.
    raise unless @request&.submission_key && current_user.reimbursement_requests.exists?(submission_key: @request.submission_key)

    redirect_to reimbursements_path, status: :see_other,
      notice: "We already received this request. Check your history for the saved details. No second request was created."
  end

  def show
    @request = current_user.reimbursement_requests.with_attached_receipts.find(params[:id])
    prepare_withdrawal if @request.member_editable?
  end

  def edit
    @request = current_user.reimbursement_requests.with_attached_receipts.find(params[:id])
    unless @request.member_editable?
      return render :show if turbo_frame_request?

      return edit_unavailable
    end

    prepare_edit
  end

  def update
    saved = change_pending_request do
      prepare_edit
      fields = params.require(:reimbursement_request).permit(*@request.correction_fields, receipt_uploads: [], remove_receipt_ids: [])
      uploads = fields.delete(:receipt_uploads).to_a.compact_blank
      @uploads_submitted = uploads.any?
      @remove_ids = fields.delete(:remove_receipt_ids).to_a.compact_blank.map(&:to_s).uniq
      @request.update_from_member(fields, uploads: uploads, remove_ids: @remove_ids)
    end

    if saved
      redirect_to reimbursements_path, notice: "On belay! Your reimbursement request was saved.", status: :see_other
    elsif @request.errors.any?
      render_form_errors(:edit)
    else
      edit_unavailable
    end
  end

  def withdraw
    # Only change the saved status. No edit fields or receipt removals are submitted.
    withdrawn = change_pending_request { @request.update_attribute!(:status, :withdrawn) }
    return edit_unavailable unless withdrawn

    redirect_to reimbursements_path(status: "withdrawn"), notice: "Your reimbursement request was withdrawn.", status: :see_other
  end

  private

  def render_form_errors(page)
    # Keep the original file input in the browser. Every retry still validates the actual uploads.
    if request.format.turbo_stream?
      render turbo_stream: turbo_stream.replace("reimbursement-errors", partial: "reimbursements/errors"),
        status: :unprocessable_entity
    else
      render page, status: :unprocessable_entity
    end
  end

  def change_pending_request
    ReimbursementRequest.transaction do
      @request = current_user.reimbursement_requests.lock.find(params[:id])
      next unless @request.member_editable? && params[:version] == @request.review_version

      yield
    end
  end

  def require_reimbursement_login
    return if user_signed_in?

    destination = request.post? ? new_reimbursement_path : request.fullpath
    destination = reimbursements_path if request.patch? || request.put?
    redirect_to new_session_path(return_to: destination), alert: "Please log in to access reimbursements."
  end

  def prepare_edit
    @campgrounds = Campground.order(:name) if @request.campsite_registration?
    @saved_receipts = @request.receipts_attachments.to_a
    @remove_ids = []
    prepare_withdrawal
  end

  def prepare_withdrawal
    @saved_label = [ @request.paid_to, @request.expense_label ].compact.join(" · ")
    @saved_amount = @request.fees_paid
    @saved_date = @request.club_expense? ? @request.expense_date : @request.arrival_date
    @version = @request.review_version
  end

  def edit_unavailable
    redirect_to reimbursements_path, status: :see_other,
      alert: "This request changed or is no longer editable. Check the latest details in your reimbursement history."
  end

  def build_request(type)
    unless ReimbursementRequest.request_types.key?(type)
      flash.now[:alert] = "Choose a reimbursement type to continue."
      return render :choose, status: :unprocessable_entity
    end

    @request = current_user.reimbursement_requests.build(request_type: type, submission_key: SecureRandom.uuid)
    @campgrounds = Campground.order(:name) if @request.campsite_registration?
  end
end

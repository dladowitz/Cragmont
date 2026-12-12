class ReimbursementsController < ApplicationController
  before_action :require_reimbursement_login

  def index
    @destination = current_user.payout_destination
    @requests_by_status = current_user.reimbursement_requests.includes(:campground, :receipts_attachments)
      .order(created_at: :desc, id: :desc).group_by(&:status)
  end

  def requests
    redirect_to reimbursements_path
  end

  def receipt
    submission = current_user.reimbursement_requests.find(params[:id])
    image = submission.receipts_attachments.find(params[:attachment_id])
    send_data image.download, type: image.content_type, filename: image.filename.to_s, disposition: :inline
  end

  def new
    @request = current_user.reimbursement_requests.build
    @campgrounds = Campground.order(:name)
  end

  def create
    @request = current_user.reimbursement_requests.build(request_params)
    if @request.save
      redirect_to reimbursements_path, notice: "Your campsite reimbursement request was submitted.", status: :see_other
    else
      @campgrounds = Campground.order(:name)
      render :new, status: :unprocessable_entity
    end
  end

  private

  def require_reimbursement_login
    return if user_signed_in?

    destination = request.post? ? new_reimbursement_path : request.path
    redirect_to new_session_path(return_to: destination), alert: "Please log in to access reimbursements."
  end

  def request_params
    params.require(:reimbursement_request).permit(
      :campground_id, :campsite_number, :arrival_date, :checkout_date, :registration_number, :fees_paid, receipt_uploads: []
    )
  end
end

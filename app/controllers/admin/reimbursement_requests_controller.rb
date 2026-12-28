class Admin::ReimbursementRequestsController < Admin::BaseController
  include ReimbursementReceipts

  PER_PAGE = 50

  before_action { authorize ReimbursementRequest, :index? }

  def index
    @status = params[:status].presence_in(ReimbursementRequest::STATUS_FILTERS) || "pending"
    requests = case @status
    when "pending" then ReimbursementRequest.finance_pending
    when "all" then ReimbursementRequest.all
    else ReimbursementRequest.where(status: @status)
    end

    @total_requests = requests.count
    @total_pages = [ @total_requests.fdiv(PER_PAGE).ceil, 1 ].max
    @current_page = params[:page].to_s.to_i.clamp(1, @total_pages)
    @requests = requests.includes(:campground, :user, campsite_reimbursement: { attempts: :initiated_by },
      campsite: [ :trip, :registration_reimbursement_recorded_by, { campsite_reimbursement: { attempts: :initiated_by } } ])
      .order(created_at: :desc, id: :desc)
      .offset((@current_page - 1) * PER_PAGE).limit(PER_PAGE)
  end

  # Resolve sensitive details only after a finance admin chooses to open Venmo.
  def venmo
    submission = ReimbursementRequest.find(params[:id])
    authorize submission, :open_venmo?
    return head :conflict unless request.headers["X-Reimbursement-Version"] == submission.payment_link_version

    destination = submission.user.payout_destination
    note = helpers.payment_link_note(submission, destination)
    return render json: {} unless note

    render json: { recipient: destination.identifier_for_payout, amount: helpers.reimbursement_decimal_amount(submission), note: note }
  end

  def paypal_me
    submission = ReimbursementRequest.find(params[:id])
    authorize submission, :open_paypal_me?
    no_store
    return head :conflict unless request.headers["X-Reimbursement-Version"] == submission.payment_link_version

    render json: { recipient: submission.user.payout_destination.identifier_for_payout, amount: helpers.reimbursement_decimal_amount(submission) }
  end

  def deny
    @submission = ReimbursementRequest.find(params[:id])
    saved = @submission.deny_reimbursement(reviewer: current_user, reason: params.permit(:denial_reason)[:denial_reason],
      version: params[:version])

    if saved
      redirect_to admin_reimbursement_requests_path(filters), notice: "Reimbursement denied.", status: :see_other
    elsif @submission.errors.any?
      @submission.restore_attributes(%i[status denied_by_id denied_at])
      @show_denial = true
      prepare_details
      render :edit, status: :unprocessable_entity
    else
      redirect_to edit_admin_reimbursement_request_path(@submission, filters),
        alert: "This request changed. Review its current status before denying it.", status: :see_other
    end
  end

  def record_manual_reimbursement
    @submission = ReimbursementRequest.find(params[:id])
    @manual_values = params.expect(manual_reimbursement: %i[registration_reimbursed_by_id registration_reimbursement_method
      registration_reimbursed_at registration_reimbursement_notes manual_reference])
    CampsiteReimbursementPayment.new(@submission.campsite || @submission, current_user).record_manual!(
      from_request: @submission, version: params[:manual_version],
      sender_id: @manual_values[:registration_reimbursed_by_id], method: @manual_values[:registration_reimbursement_method],
      date: @manual_values[:registration_reimbursed_at], notes: @manual_values[:registration_reimbursement_notes],
      reference: @manual_values[:manual_reference]
    )
    redirect_to admin_reimbursement_requests_path(filters.presence || { status: "paid" }),
      notice: "Manual reimbursement recorded. No money was sent.", status: :see_other
  rescue CampsiteReimbursementPayment::Unavailable, ActiveRecord::RecordInvalid => error
    @submission.reload
    prepare_details
    if @manual_version && @manual_version == params[:manual_version]
      @manual_error = error.message
      render :edit, status: :unprocessable_entity
    else
      redirect_to edit_admin_reimbursement_request_path(@submission, filters), alert: error.message, status: :see_other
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
    @submission = ReimbursementRequest.with_attached_receipts.find(params[:id])
    prepare_details
  end

  # Reject stale forms from the former combined review and payment page.
  def update
    head :forbidden
  end

  def receipt
    send_receipt ReimbursementRequest.find(params[:id])
  end

  private

  def filters
    params.permit(:page, :status)
  end

  def prepare_details
    no_store
    @filters = filters
    @receipts = @submission.receipts_attachments.to_a
    @version = @submission.errors.any? ? params[:version] : @submission.review_version
    @payment_subject = @submission.campsite || @submission
    @payment_destination = @submission.user.payout_destination if policy(@submission.user).manage_reimbursement_account?
    if @submission.errors.empty? && policy(@submission).payable?
      @manual_version = @submission.manual_reimbursement_version
      @manual_values ||= {
        registration_reimbursed_at: PacificTime.date(Time.current),
        registration_reimbursement_method: @payment_destination&.wallet
      }
    end
    if @manual_version && @payment_destination&.confirmed_at && @payment_destination.recipient_type_supported? && !@submission.user.deleted_at?
      @copy_amount = helpers.reimbursement_decimal_amount(@submission)
    end
    @display_amount = @copy_amount ? "$#{@copy_amount}" : helpers.number_to_currency(@submission.fees_paid)
  end
end

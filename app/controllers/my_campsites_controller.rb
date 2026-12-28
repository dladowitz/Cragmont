class MyCampsitesController < ApplicationController
  before_action :require_campsite_login
  before_action :no_store

  def index
    @history = UserCampsiteHistory.new(current_user, params)
  end

  def retract_report
    site = current_user.registered_campsites.find(params[:id])
    return head :unprocessable_entity unless params[:confirm_retraction] == "1"

    CampsiteReimbursementPayment.new(site, current_user).retract_report!(version: params[:version])
    refresh_history(site, "Marked as not reimbursed. Finance can pay this reservation again.")
  rescue CampsiteReimbursementPayment::Unavailable
    refresh_stale_report
  end

  def update
    site = current_user.registered_campsites.find(params[:id])
    fields = params.fetch(:receipt, {})
    fields = fields.is_a?(ActionController::Parameters) ? fields.permit(:payer_id, :payment_method, :paid_on, :notes, :version) : {}
    details = { sender_id: fields[:payer_id], method: fields[:payment_method], date: fields[:paid_on],
      notes: fields[:notes], version: fields[:version] }
    CampsiteReimbursementPayment.new(site, current_user).report_received!(**details)
    refresh_history(site, "Reimbursement recorded.")
  rescue CampsiteReimbursementPayment::Unavailable, ActiveRecord::RecordNotUnique => error
    site = current_user.registered_campsites.find(params[:id])
    version = site.member_reimbursement_version
    if site.registration_reimbursed?
      refresh_history(site, "This campsite was already marked paid.")
    elsif version && fields[:version] == version && error.is_a?(CampsiteReimbursementPayment::Unavailable)
      render_errors(site, fields, error.message)
    else
      refresh_stale_report
    end
  end

  private

  def refresh_stale_report
    site = current_user.registered_campsites.find(params[:id])
    refresh_history(site, "This reservation changed. Review its current status before trying again.", stale: true)
  end

  def require_campsite_login
    return if user_signed_in?

    redirect_to new_session_path(return_to: action_name == "index" ? request.fullpath : my_campsites_path),
      alert: "Please log in to view your campsites."
  end

  def refresh_history(site, message, stale: false)
    history = UserCampsiteHistory.new(current_user, params)
    focus = history.focus_after(site)
    respond_to do |format|
      format.turbo_stream do
        render turbo_stream: turbo_stream.replace("profile-campsites", partial: "my_campsites/history",
          locals: { history: history, focus: focus, focus_filter: focus.nil?, message: message, stale: stale }),
          status: stale ? :conflict : :ok
      end
      format.html do
        anchor = focus ? helpers.dom_id(focus, :payment) : "campsite-payments"
        flash[stale ? :alert : :notice] = message
        redirect_to my_campsites_path(**history.query, anchor: anchor), status: :see_other
      end
    end
  end

  def render_errors(site, fields, message)
    respond_to do |format|
      format.turbo_stream do
        render turbo_stream: turbo_stream.update(helpers.dom_id(site, :receipt_errors),
          partial: "my_campsites/errors", locals: { message: message }), status: :unprocessable_entity
      end
      format.html do
        @invalid_site, @fields, @error = site, fields, message
        @history = UserCampsiteHistory.new(current_user, params)
        render :index, status: :unprocessable_entity
      end
    end
  end
end

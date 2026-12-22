class Admin::BaseController < ApplicationController
  before_action :require_admin_login
  before_action :require_admin_access

  def landing
    redirect_to current_user.general_admin_access? ? admin_trips_path : admin_jobs_path
  end

  private

  def require_admin_login
    return if user_signed_in?

    respond_to do |format|
      format.html { redirect_to new_session_path, alert: "Please log in to access admin pages." }
      format.json { render json: { message: "Please log in to access admin pages." }, status: :unauthorized }
      format.any { head :unauthorized }
    end
  end

  def require_admin_access
    return if current_user.general_admin_access?
    return if current_user.technical_admin? && technical_action?

    raise Pundit::NotAuthorizedError
  end

  # Technical access is opt-in. Existing controllers can assume general admin access.
  def technical_action?
    case controller_path
    when "admin/waivers" then %w[index show].include?(action_name)
    when "admin/base" then action_name == "landing"
    when "admin/finances" then action_name == "payment_settings"
    when "admin/payment_providers", "admin/jobs", "admin/memory", "admin/memory_recordings", "admin/sensitive_admins", "admin/permissions"
      true
    else
      false
    end
  end
end

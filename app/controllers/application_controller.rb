class ApplicationController < ActionController::Base
  include Pundit::Authorization

  # Only allow modern browsers supporting webp images, web push, badges, import maps, CSS nesting, and CSS :has.
  allow_browser versions: :modern

  # Changes to the importmap will invalidate the etag for HTML responses
  stale_when_importmap_changes

  after_action :prevent_authenticated_response_caching

  helper_method :current_user, :user_signed_in?

  rescue_from WaiverSigning::InvalidReference do
    redirect_back fallback_location: root_path, status: :see_other,
      alert: "This waiver session is no longer valid. Please reopen the waiver to review and sign it."
  end

  rescue_from Pundit::NotAuthorizedError, with: :user_not_authorized

  private

  def prevent_authenticated_response_caching
    response.headers["Cache-Control"] = "private, no-store" if user_signed_in?
  end

  def current_user
    return nil if session[:user_id].blank?

    @current_user ||= User.find_by(id: session[:user_id], session_version: session.fetch(:user_version, 0))
  end

  def sign_in(user)
    raise ActiveRecord::RecordNotFound if user.deleted_at?

    reset_session
    session[:user_id] = user.id
    session[:user_version] = user.session_version
    @current_user = user
  end

  def user_signed_in?
    current_user.present?
  end

  def require_login
    return if user_signed_in?

    redirect_to new_session_path, alert: "Please log in to sign up for trips."
  end

  def user_not_authorized
    message = "Wow, that was a whipper. You do not have permission to access that page."

    respond_to do |format|
      format.html { redirect_back fallback_location: root_path, alert: message }
      format.json { render json: { message: message }, status: :forbidden }
      format.any { head :forbidden }
    end
  end
end

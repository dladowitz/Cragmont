class ProfileClubEmailGroupsController < ApplicationController
  before_action :require_login

  def show
    return redirect_to profile_path unless turbo_frame_request?

    @status = ClubEmailGroup.new.status(current_user.email)
    @pending = %w[requested pending].include?(current_user.club_email_group_signup)
    @editing = turbo_frame_request_id == "edit-club-email-group"
    if @editing && %i[subscribed unsubscribed].include?(@status)
      @checked = @status == :subscribed || @pending
      @snapshot = ProfileEmailGroupPreference.new(current_user).snapshot(@checked)
    end
    render layout: false
  end
end

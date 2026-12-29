class Admin::UserEmailGroupsController < Admin::BaseController
  def show
    @user = User.find(params[:user_id])
    authorize @user, :manage_email_groups?
    if turbo_frame_request_id == "user-google-groups"
      @memberships = CccMembersDirectory.new.memberships(@user.email)
      return render :memberships, layout: false
    end

    authorize @user, :update?
    return redirect_to edit_admin_user_path(@user) unless turbo_frame_request?

    @membership = CccMembersDirectory.new.lookup(@user.email)
    @states = AdminEmailGroup::GROUPS.keys.index_with { |name| AdminEmailGroup.new(name).status(@user.email) }
    @snapshot = AdminEmailGroupSelection.new(current_user, @user).snapshot(@states)
    render layout: false
  end
end

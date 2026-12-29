class Admin::UsersController < Admin::BaseController
  HISTORY_PAGE_SIZE = 10
  HistoryPage = Data.define(:records, :page, :pages)

  before_action :set_user, only: %i[show financial_activity edit update destroy email_waiver_request]
  before_action :load_group_changes, only: %i[show edit update]
  before_action :set_roles, only: %i[new edit create update]

  def index
    authorize User
    @users = User.order(:first_name, :last_name)
  end

  def show
    authorize @user
    @coordinated_trips = @user.coordinated_trips.order(start_date: :asc, name: :asc)
    @trip_history_rows = UserTripHistory.for_user(@user)
    @waivers = @user.waivers.includes(:waiver_version, :trip, :waiver_minors, campsite_signup: [ :trip, :campsite, :campsite_signup_minors ]).with_attached_document.current_first
  end

  def financial_activity
    authorize @user, :show?
    no_store
    @reservations = history_page(@user.registered_campsites.where(trip_id: policy_scope(Trip).select(:id))
      .preload(:trip, :campground, :campsite_cancellation, :reimbursement_request, campsite_reimbursement: :attempts)
      .order(arrival_date: :desc, id: :desc), :reservations_page)
    @requests = reimbursement_history
  end

  def new
    @user = User.new
    authorize @user
  end

  def edit
    authorize @user
  end

  def create
    @user = User.new(user_params)
    authorize @user

    if @user.save
      redirect_to admin_user_path(@user), notice: "User was created."
    else
      render :new, status: :unprocessable_entity
    end
  end

  def update
    groups = nil
    saved = @user.with_lock do
      authorize @user
      attributes = user_params_for_update
      requested_change = attributes.key?(:member) && @user.member? != ActiveModel::Type::Boolean.new.cast(attributes[:member])
      next false unless valid_membership_edit?(attributes, requested_change)

      if params.key?(:group_snapshot) || params.key?(:groups)
        authorize @user, :manage_email_groups?
        groups = AdminEmailGroupSelection.new(current_user, @user)
        next false unless groups.prepare(params[:group_snapshot], params[:groups], attributes)
      end

      # An explicit No must also cancel a pending lookup when member is already false.
      if attributes.key?(:member) && @user.directory_membership_status == "pending"
        @user.directory_membership_status = nil
      end
      next false unless @user.update(attributes)

      CccGroupChange.record!(@user, current_user) if requested_change && @user.saved_change_to_member?
      true
    end
    if saved
      feedback = groups ? groups.sync_after_save : { notice: "User was updated." }
      redirect_to admin_user_path(@user), **feedback
    else
      render :edit, status: :unprocessable_entity
    end
  end

  def destroy
    @user.with_lock do
      authorize @user
      if @user.coordinated_trips.exists?
        return redirect_to admin_user_path(@user), alert: "Reassign this user's trips before deleting the account.", status: :see_other
      end

      @user.soft_delete!
    end
    redirect_to admin_users_path, flash: { danger: "User was deleted." }, status: :see_other
  rescue ActiveRecord::RecordInvalid, ActiveRecord::RecordNotDestroyed
    redirect_to admin_user_path(@user), alert: "This account could not be deleted.", status: :see_other
  end

  def email_waiver_request
    authorize @user, :show?

    if @user.email.blank?
      message = "Wow, that was a whipper. #{@user.full_name} does not have an email address."
      respond_to do |format|
        format.html { redirect_to admin_user_path(@user), alert: message }
        format.json { render json: { message: message, button_text: "Email failed" }, status: :unprocessable_entity }
      end
    else
      WaiverRequestMailer.with(
        user: @user,
        requested_by: current_user,
        waiver_url: waiver_request_url(waiver_request_token(@user))
      ).sign_request.deliver_now
      message = "On belay! The waiver signing request was emailed to #{@user.full_name}."
      respond_to do |format|
        format.html { redirect_to admin_user_path(@user), notice: message }
        format.json { render json: { message: message, button_text: "Email sent" } }
      end
    end
  end

  private

  def reimbursement_history
    access = policy(ReimbursementRequest)
    return unless access.index? || access.campsite_review?

    requests = @user.reimbursement_requests
    unless access.index?
      requests = policy_scope(requests, policy_scope_class: ReimbursementRequestPolicy::CampsiteReviewScope)
    end
    history_page(requests.preload(:campground).order(created_at: :desc, id: :desc), :requests_page)
  end

  def history_page(scope, parameter)
    pages = [ scope.count.fdiv(HISTORY_PAGE_SIZE).ceil, 1 ].max
    page = params[parameter].to_s.to_i.clamp(1, pages)
    HistoryPage.new(scope.offset((page - 1) * HISTORY_PAGE_SIZE).limit(HISTORY_PAGE_SIZE).to_a, page, pages)
  end

  def valid_membership_edit?(attributes, requested_change)
    if params.key?(:user_version) && params[:user_version] != @user.updated_at.iso8601(6)
      @user.errors.add(:base, "This account changed. Review the latest details before saving.")
      return false
    end
    return true unless attributes.key?(:member)

    value = attributes[:member].to_s
    unless %w[true false 1 0].include?(value)
      @user.errors.add(:member, :invalid)
      return false
    end
    return true unless requested_change

    if params[:user_version].blank?
      @user.errors.add(:base, "Reload the editor before changing club membership.")
    elsif attributes.key?(:email) && User.normalize_value_for(:email, attributes[:email]) != @user.email
      @user.errors.add(:base, "Save the email change separately, then review the address before changing membership.")
    elsif @user.member? && params[:confirm_group_removal] != "yes"
      @user.errors.add(:base, "Confirm removal from CCC Members before saving.")
    end
    @user.errors.empty?
  end

  def load_group_changes
    return unless policy(@user).update?

    @group_changes = CccGroupChange.where(user_id: @user.id).includes(:requested_by).order(id: :desc)
  end

  def set_user
    @user = User.find(params[:id])
  end

  def set_roles
    Role.seed_defaults!
    @roles = Role.where.not(slug: Role::SENSITIVE_SLUGS).order(:name)
  end

  def waiver_request_token(user)
    user.signed_id(purpose: :standalone_waiver_request)
  end

  def user_params
    params.require(:user).permit(:first_name, :last_name, :email, :phone, :member, :password, :password_confirmation, role_ids: []).tap do |attributes|
      if attributes.key?(:role_ids)
        ids = @roles.where(id: attributes[:role_ids]).ids
        ids.concat(@user.roles.where(slug: Role::SENSITIVE_SLUGS).ids) if @user&.persisted?
        attributes[:role_ids] = ids
      end
    end
  end

  def user_params_for_update
    user_params.tap do |permitted_params|
      if permitted_params[:password].blank? && permitted_params[:password_confirmation].blank?
        permitted_params.delete(:password)
        permitted_params.delete(:password_confirmation)
      end
    end
  end
end

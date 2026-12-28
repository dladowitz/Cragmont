class Admin::ReimbursementNotificationsController < Admin::BaseController
  before_action :load_inbox

  def show
    @selected = @subscriptions.pluck(:user_id)
  end

  def update
    ids = params.expect(user_ids: []).compact_blank.uniq
    eligible = @reviewers.index_by { |user| user.id.to_s }
    @selected = ids.filter_map { |id| eligible[id]&.id }
    if @selected.size != ids.size
      @error = "The list of eligible admins changed. Check your selections and save again."
      return render :show, status: :unprocessable_entity
    end

    ReimbursementSubscription.transaction do
      @subscriptions.where.not(user_id: @selected).delete_all
      @selected.each { |id| @subscriptions.find_or_create_by!(user_id: id) }
    end
    redirect_to @back_path, notice: "Notification settings saved.", status: :see_other
  end

  private

  def load_inbox
    inbox = request.path_parameters.fetch(:inbox)
    case inbox
    when "campsite_cancellation"
      authorize Trip, :view_campsite_cancellations?
      @title = "Campsite Cancellations · Notify Admins"
      @question = "Who should get an email when a reservation holder confirms a campsite cancellation?"
      @back_path = admin_campsite_cancellations_path
    when "finance"
      authorize ReimbursementRequest, :index?
      @title = "Reimbursement Requests · Notify Admins"
      @question = "Who should get an email when a new request is ready for Finance?"
      @back_path = admin_reimbursement_requests_path
    when "campsite_review"
      authorize ReimbursementRequest, :manage_campsite_notifications?
      @title = "Campsite Review · Notify Admins"
      @question = "Who should get an email when a new campsite needs review?"
      @back_path = admin_campsite_reviews_path
    else
      raise ActiveRecord::RecordNotFound
    end
    no_store
    @subscriptions = ReimbursementSubscription.where(inbox: inbox)
    @reviewers = ReimbursementSubscription.reviewers(inbox)
  end
end

class Admin::DeletedUsersController < Admin::BaseController
  before_action { authorize User, :manage_deleted? }

  def index
    @users = User.deleted.order(deleted_at: :desc, id: :desc)
  end

  def restore
    User.transaction do
      User.deleted.lock.find(params[:id]).restore!
    end
    redirect_to admin_deleted_users_path, notice: "On belay! Account restored.", status: :see_other
  rescue ActiveRecord::RecordInvalid
    redirect_to admin_deleted_users_path, alert: "This account could not be restored.", status: :see_other
  end

  def destroy
    User.deleted.find(params[:id]).permanently_delete!
    redirect_to admin_deleted_users_path, flash: { danger: "Account permanently deleted." }, status: :see_other
  rescue ActiveRecord::InvalidForeignKey, ActiveRecord::RecordNotDestroyed, ActiveRecord::RecordInvalid
    redirect_to admin_deleted_users_path, alert: "Linked records prevented permanent deletion. The account remains deleted and can still be restored.", status: :see_other
  end
end

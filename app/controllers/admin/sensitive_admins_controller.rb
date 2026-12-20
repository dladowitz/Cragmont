class Admin::SensitiveAdminsController < Admin::BaseController
  def index
    authorize :sensitive_admin
    @super_admins = roster("platform_admin", policy(:sensitive_admin).add_super?)
    @technical = roster("technical_admin", policy(:sensitive_admin).add_technical?)
    @financial = roster("finance_admin", policy(:sensitive_admin).manage_financial?)
  end

  def add_super
    grant("platform_admin", :add_super?, "Super Admin")
  end

  def add_technical
    grant("technical_admin", :add_technical?, "Technical Admin")
  end

  def add_financial
    grant("finance_admin", :manage_financial?, "Financial Admin")
  end

  def remove_super
    revoke("platform_admin", :remove_super?)
  end

  def remove_technical
    revoke("technical_admin", :remove_technical?)
  end

  def remove_financial
    revoke("finance_admin", :manage_financial?)
  end

  private

  def revoke(slug, permission)
    authorize :sensitive_admin, permission
    role = Role.find_by!(slug: slug)
    message = role.with_lock do
      UserRole.uncached do
        authorize :sensitive_admin, permission
        user = User.lock.find(params.require(:user_id))
        membership = role.user_roles.find_by(user: user)
        if !membership
          { alert: "This role was already removed." }
        elsif slug == "platform_admin" && role.user_roles.count <= 1
          { alert: "Add another Super Admin before removing the last one." }
        else
          membership.destroy!
          { notice: "#{role.name} access removed." }
        end
      end
    end
    current_user.reload if params[:user_id].to_s == current_user.id.to_s
    destination = policy(:sensitive_admin).index? ? admin_sensitive_admins_path : root_path
    redirect_to destination, **message, status: :see_other
  end

  def roster(slug, editable)
    role = Role.find_by!(slug: slug)
    accounts = User.select(:id, :first_name, :last_name, :email).order(:first_name, :last_name, :id)
    members = role.user_roles.select(:user_id)
    { admins: accounts.where(id: members),
      candidates: editable ? accounts.where.not(email: [ nil, "" ]).where.not(id: members) : nil }
  end

  def grant(slug, permission, label)
    authorize :sensitive_admin, permission
    role = Role.find_by!(slug: slug)
    role.with_lock do
      # A competing first grant may have committed while we waited for this role.
      UserRole.uncached { authorize :sensitive_admin, permission }
      user = User.where.not(email: [ nil, "" ]).lock.find(params.require(:user_id))
      role.user_roles.find_or_create_by!(user: user)
    end
    redirect_to admin_sensitive_admins_path, notice: "On belay! #{label} access confirmed.", status: :see_other
  end
end

class UserPolicy < ApplicationPolicy
  def index?
    site_admin_access? || finance_admin?
  end

  def show?
    user&.general_admin_access?
  end

  def create?
    site_admin_access?
  end

  def update?
    platform_admin? || (site_admin_access? && !(record.is_a?(User) && record.role_slugs.intersect?(Role::SENSITIVE_SLUGS)))
  end

  def destroy?
    update? && !(record.is_a?(User) && record.platform_admin?)
  end

  def manage_deleted?
    platform_admin?
  end

  def assign_roles?
    update?
  end

  def manage_email_groups?
    site_admin_access?
  end

  def view_payment_provider?
    global_finance_admin?
  end

  def individual_payment_settings?
    # The separate lookup also requires its existing technical access.
    platform_admin? || (finance_admin? && user.technical_admin?)
  end

  def manage_payment_provider?
    platform_admin?
  end

  def manage_reimbursement_account?
    global_finance_admin?
  end
end

class UserPolicy < ApplicationPolicy
  def index?
    manage_reimbursement_account?
  end

  def show?
    user&.admin_access?
  end

  def create?
    super_admin?
  end

  def update?
    super_admin?
  end

  def destroy?
    super_admin?
  end

  def assign_roles?
    super_admin?
  end

  def manage_payment_provider?
    global_finance_admin?
  end

  def manage_reimbursement_account?
    global_finance_admin?
  end
end

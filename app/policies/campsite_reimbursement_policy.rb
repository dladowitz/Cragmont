class CampsiteReimbursementPolicy < ApplicationPolicy
  def index?
    global_finance_admin?
  end
end

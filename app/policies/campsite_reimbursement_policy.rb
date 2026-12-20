class CampsiteReimbursementPolicy < ApplicationPolicy
  def index?
    global_finance_admin? || trip_admin? || user&.coordinated_trips&.exists?
  end
end

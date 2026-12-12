class ReimbursementRequestPolicy < ApplicationPolicy
  def add_campsite?
    index? && (global_trip_admin? || user.coordinated_trips.exists?)
  end

  def index?
    global_finance_admin?
  end
end

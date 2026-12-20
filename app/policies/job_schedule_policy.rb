class JobSchedulePolicy < ApplicationPolicy
  def index?
    super_admin?
  end

  def run_now?
    super_admin?
  end

  def update?
    super_admin?
  end
end

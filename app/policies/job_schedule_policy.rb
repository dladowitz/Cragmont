class JobSchedulePolicy < ApplicationPolicy
  def index?
    backend_admin?
  end

  def run_now?
    manage_backend?
  end

  def update?
    manage_backend?
  end
end

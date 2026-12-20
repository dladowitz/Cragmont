class ProcessMemoryPolicy < ApplicationPolicy
  def show?
    backend_admin?
  end

  def manage?
    manage_backend?
  end

  def sample?
    backend_admin?
  end
end

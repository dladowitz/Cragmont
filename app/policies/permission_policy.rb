class PermissionPolicy < ApplicationPolicy
  def index?
    backend_admin?
  end
end

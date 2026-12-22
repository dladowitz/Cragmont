class WaiverPolicy < ApplicationPolicy
  def index?
    user&.admin_access?
  end
  alias_method :show?, :index?

  def history?
    site_admin_access?
  end
  alias_method :backup?, :history?

  def manage?
    platform_admin?
  end
end

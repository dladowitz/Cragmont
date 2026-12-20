class TripDetailsEmailTemplatePolicy < ApplicationPolicy
  def index?
    site_admin_access?
  end

  def edit?
    site_admin_access?
  end

  def update?
    site_admin_access?
  end

  def preview?
    site_admin_access?
  end
end

class ContentPagePolicy < ApplicationPolicy
  def index?
    site_admin_access? || trip_admin?
  end

  def edit?
    site_admin_access? || class_reminder_for_trip_admin?
  end

  def update?
    edit?
  end

  def preview?
    site_admin_access? || trip_admin?
  end

  private

  def class_reminder_for_trip_admin?
    trip_admin? && record.respond_to?(:slug) && record.slug == "class_reminder"
  end
end

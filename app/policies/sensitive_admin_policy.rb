class SensitiveAdminPolicy < ApplicationPolicy
  def index?
    backend_admin?
  end

  def add_super?
    platform_admin? || first_grant?("platform_admin")
  end

  def add_technical?
    manage_backend? || first_grant?("technical_admin")
  end

  def remove_super?
    platform_admin?
  end

  def remove_technical?
    manage_backend?
  end

  def manage_financial?
    platform_admin?
  end

  private

  def first_grant?(slug)
    user&.super_admin? && !UserRole.joins(:role).exists?(roles: { slug: slug })
  end
end

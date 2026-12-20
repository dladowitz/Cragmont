class SiteSettingPolicy < ApplicationPolicy
  def payment_settings?
    global_finance_admin? || user&.technical_admin?
  end

  def update_payment_provider?
    platform_admin?
  end

  def update_processing_fees?
    platform_admin?
  end

  def show?
    site_admin_access?
  end

  def update?
    site_admin_access?
  end
end

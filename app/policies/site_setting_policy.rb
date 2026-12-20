class SiteSettingPolicy < ApplicationPolicy
  def payment_settings?
    global_finance_admin?
  end

  def show?
    super_admin?
  end

  def update?
    super_admin?
  end
end

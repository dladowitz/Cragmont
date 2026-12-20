require "test_helper"

class Admin::FinancesControllerTest < ActionDispatch::IntegrationTest
  setup do
    log_in_as(users(:alex))
  end

  test "super admin can view the finances hub" do
    users(:alex).roles = [ roles(:platform_admin) ]
    get admin_finances_url

    assert_response :success
    assert_select ".admin-nav summary", text: "Finances"
    assert_select "h2", "Finances"
    assert_select ".finance-action-list a[href='#{admin_campsite_reimbursements_path}']", text: "Campsite Reimbursements"
    assert_select ".finance-action-list button[disabled]", text: "Trip Profitability — Coming soon"
    assert_select ".finance-action-list button[disabled]", text: "TBD — Coming soon", count: 0
  end

  test "finance and trip admins can view the finances hub" do
    %w[finance_admin trip_admin].each do |role_slug|
      admin = create_user!("#{role_slug}@example.com")
      assign_role(admin, role_slug)
      delete session_url
      log_in_as(admin)

      get admin_finances_url

      assert_response :success
      assert_select ".admin-nav summary", text: "Finances"
    end
  end

  test "assigned campsite coordinator can view the finances hub" do
    coordinator = create_user!("coordinator@example.com")
    trips(:jtree).update!(campsite_coordinator: coordinator)
    delete session_url
    log_in_as(coordinator)

    get admin_finances_url

    assert_response :success
    assert_select ".admin-nav summary", text: "Finances"
  end

  test "user without admin access cannot view the finances hub" do
    delete session_url
    log_in_as(users(:sam))

    get admin_finances_url

    assert_redirected_to root_url
    assert_equal "Wow, that was a whipper. You do not have permission to access that page.", flash[:alert]
  end

  test "trip admins cannot open payment settings or reimbursement requests from Finances" do
    assign_role(users(:sam), :trip_admin)
    delete session_url
    log_in_as(users(:sam))
    get admin_finances_path
    assert_select ".admin-nav a[href=?]", admin_payment_settings_path, count: 0
    assert_select ".admin-nav a[href=?]", admin_reimbursement_requests_path, count: 0
    assert_select ".admin-nav a[href=?]", admin_campsite_reimbursements_path
    get admin_payment_settings_path
    assert_redirected_to root_path
  end

  test "finance admins can view payment settings without changing club defaults" do
    assign_role(users(:sam), :finance_admin)
    delete session_url
    log_in_as(users(:sam))
    get admin_payment_settings_path
    assert_response :success
    assert_select "h2", "Payment Settings"
    assert_select "form[action=?]", admin_payment_provider_path, count: 0
    assert_select "form[action=?]", admin_processing_fees_path, count: 0
  end

  test "only super admins can set processing fees independently" do
    users(:alex).roles = [ roles(:platform_admin) ]
    get admin_payment_settings_path
    assert_select "form[action=?] input[type=checkbox]", admin_processing_fees_path, count: 2
    settings = SiteSetting.current
    assert_not settings.charge_member_processing_fee?
    assert_not settings.charge_non_member_processing_fee?
    patch admin_processing_fees_path, params: { site_setting: { charge_member_processing_fee: "0", charge_non_member_processing_fee: "1" } }
    assert_redirected_to admin_payment_settings_path
    assert settings.reload.charge_processing_fee_for?(users(:sam))
    assert_not settings.charge_processing_fee_for?(users(:alex))
    delete session_url
    finance = create_user!("finance-fees@example.com")
    assign_role(finance, "finance_admin")
    log_in_as(finance)
    patch admin_processing_fees_path, params: { site_setting: { charge_member_processing_fee: "1", charge_non_member_processing_fee: "0" } }
    assert_not settings.reload.charge_member_processing_fee?
    assert settings.charge_non_member_processing_fee?
  end

  private

  def create_user!(email)
    User.create!(
      first_name: "Finley",
      last_name: "Crux",
      email: email,
      password: "password"
    )
  end
end

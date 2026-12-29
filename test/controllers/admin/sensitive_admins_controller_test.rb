require "test_helper"

class Admin::SensitiveAdminsControllerTest < ActionDispatch::IntegrationTest
  WARNING = "Technical Admins manage very sensitive settings. Do not add anyone into this unless they have a very strong grasp of backend web processes and finance payment processors."

  setup do
    @sam = users(:sam)
    @alex = users(:alex)
  end

  test "site admin bootstraps each empty roster independently but never finance" do
    log_in_as @alex
    get admin_technical_admins_path
    assert_select ".panel-header a[href=?]", admin_permissions_path, text: "View permissions"
    assert_select "#technical .sensitive-caution p", text: WARNING
    assert_select ".sensitive-admin-grant", count: 2
    assert_select "#financial form", count: 0
    post admin_super_admins_path, params: { user_id: @sam.id }
    assert @sam.reload.platform_admin?
    get admin_sensitive_admins_path
    assert_select "#super-admins form", count: 0
    assert_select "#technical form.sensitive-admin-grant", count: 1
    post admin_technical_admins_path, params: { user_id: @sam.id }
    assert @sam.reload.technical_admin?
    get admin_sensitive_admins_path
    assert_select ".sensitive-admin-grant", count: 0
    [ admin_super_admins_path, admin_technical_admins_path, admin_financial_admins_path ].each do |path|
      post path, params: { user_id: @alex.id }, as: :json
      assert_response :forbidden
    end
    assert_equal [ "super_admin" ], @alex.reload.role_slugs
  end

  test "technical roster does not block the first Super Admin" do
    assign_role(@sam, :technical_admin)
    log_in_as @alex
    get admin_sensitive_admins_path
    assert_select "#super-admins form", count: 1
    assert_select "#technical form", count: 0
    log_in_as @sam
    post admin_super_admins_path, params: { user_id: @sam.id }, as: :json
    assert_response :forbidden
    assert_difference "UserRole.count", 1 do
      2.times { post admin_technical_admins_path, params: { user_id: @alex.id } }
    end
    assert @alex.reload.technical_admin?
    assert @alex.super_admin?
  end

  test "only a Super Admin can remove another Super Admin and the final member is protected" do
    assign_role(@sam, :platform_admin)
    assign_role(@sam, :technical_admin)
    log_in_as @alex
    [ admin_super_admin_path(@sam), admin_technical_admin_path(@sam), admin_financial_admin_path(@sam) ].each do |path|
      delete path, as: :json
      assert_response :forbidden
    end
    log_in_as @sam
    get admin_sensitive_admins_path
    assert_select "#super-admins button[disabled]", text: "Remove"
    assert_select "#last-super-admin", text: /Add another/
    delete admin_super_admin_path(@sam)
    assert_match(/last one/, flash[:alert])
    delete admin_user_path(@sam), as: :json
    assert_response :forbidden
    assert @sam.reload.platform_admin?
    post admin_super_admins_path, params: { user_id: @alex.id }
    delete admin_super_admin_path(@alex)
    assert_not @alex.reload.platform_admin?
    assert @alex.super_admin?
    assert @sam.reload.platform_admin?
  end

  test "technical admins can remove only Technical Admin access" do
    assign_role(@sam, :technical_admin)
    assign_role(@alex, :platform_admin)
    assign_role(@alex, :technical_admin)
    log_in_as @sam
    get admin_sensitive_admins_path
    assert_select "#technical .removal-trigger", count: 2
    assert_select "#super-admins .removal-trigger", count: 0
    delete admin_super_admin_path(@alex), as: :json
    assert_response :forbidden
    delete admin_technical_admin_path(@alex)
    assert_not @alex.reload.technical_admin?
    assert @alex.platform_admin?
    assert @alex.super_admin?
  end

  test "user editor cannot add or drop technical access" do
    log_in_as @alex
    get edit_admin_user_path(@sam)
    assert_select "input[name='user[role_ids][]'][value=?]", roles(:technical_admin).id, count: 0
    patch admin_user_path(@sam), params: { user: { role_ids: [ roles(:technical_admin).id ] } }
    assert_not @sam.reload.technical_admin?
    assign_role(@sam, :technical_admin)
    patch admin_user_path(@sam), params: { user: { role_ids: [ roles(:finance_admin).id ] } }
    assert_redirected_to root_path
    assert @sam.reload.technical_admin?
    assert_not @sam.finance_admin?
  end

  test "super admins grant and revoke only finance access via the financial roster" do
    assign_role(@alex, :platform_admin)
    assign_role(@sam, :trip_admin)
    assign_role(@sam, :technical_admin)
    log_in_as @alex
    get admin_sensitive_admins_path
    assert_select "h2", "Sensitive Admins"
    assert_select "#financial .sensitive-caution p", "Only add people as a Financial Admin if they are going to actively manage reimbursements and moving money."
    assert_select "#financial .sensitive-caution ~ form select#financial_user_id[required] option[value=?]", @sam.id
    assert_select "#technical form.sensitive-admin-grant", count: 1
    assert_difference "UserRole.count", 1 do
      2.times { post admin_financial_admins_path, params: { user_id: @sam.id } }
    end
    follow_redirect!
    assert_select ".financial-roster li", text: /#{@sam.full_name}/, count: 1
    assert_select "#financial_user_id option[value=?]", @sam.id, count: 0
    assert_select ".financial-roster dialog form"
    patch admin_user_path(@sam), params: { user: { first_name: "Updated", role_ids: [ roles(:trip_admin).id ] } }
    assert @sam.reload.finance_admin?
    assert @sam.technical_admin?
    delete admin_financial_admin_path(@sam)
    assert_not @sam.reload.finance_admin?
    assert @sam.trip_admin?
    assert @sam.technical_admin?
  end

  test "only super admins can grant or revoke finance access even with mixed roles" do
    assign_role(@alex, :finance_admin)
    log_in_as @sam
    [ :finance_admin, :trip_admin, :technical_admin ].each do |role|
      assign_role(@sam, role)
      get admin_sensitive_admins_path
      if @sam.technical_admin?
        assert_select ".financial-roster li", text: /#{@alex.full_name}/
        assert_select "#financial form", count: 0
        assert_select "#financial .sensitive-caution"
      else
        assert_redirected_to root_path
      end
      assert_no_difference "UserRole.count" do
        post admin_financial_admins_path, params: { user_id: @alex.id }, as: :json
        assert_response :forbidden
        delete admin_financial_admin_path(@alex), as: :json
        assert_response :forbidden
      end
    end
  end

  test "neither new nor edit user forms can grant sensitive roles" do
    log_in_as @alex
    ids = [ roles(:technical_admin).id, roles(:finance_admin).id, roles(:platform_admin).id ]
    [ new_admin_user_path, edit_admin_user_path(@sam) ].each do |path|
      get path
      ids.each { |id| assert_select "input[name='user[role_ids][]'][value=?]", id, count: 0 }
      assert_select ".user-form a[href=?]", admin_sensitive_admins_path, count: 0
    end
    post admin_users_path, params: { user: { first_name: "New", last_name: "Climber", email: "new@example.test",
      password: "password", password_confirmation: "password", role_ids: ids } }
    assert_empty User.find_by!(email: "new@example.test").roles
    patch admin_user_path(@sam), params: { user: { role_ids: ids } }
    assert_empty @sam.reload.roles
  end

  test "technical access alone has a narrow landing and backend controls" do
    assign_role(@sam, :technical_admin)
    log_in_as @sam
    get admin_root_path
    assert_redirected_to admin_jobs_path
    follow_redirect!
    assert_response :success
    assert_select ".admin-nav a[href=?]", admin_sensitive_admins_path, text: "Sensitive Admins"
    assert_select ".admin-nav a[href=?]", admin_memory_path
    assert_select ".admin-nav a[href=?]", admin_payment_settings_path
    assert_no_match(/PAYPAL_(CHECKOUT|PAYOUTS)_ENABLED=/, response.body)
    assert_includes response.body, "PAYPAL_PAYOUTS_ENABLED"
    [ admin_trips_path, admin_users_path, admin_user_path(@alex), admin_campsite_reimbursements_path,
      admin_reimbursement_requests_path, admin_analytics_path, admin_help_requests_path ].each do |path|
      assert_select ".admin-nav a[href=?]", path, count: 0
    end
    [ admin_trips_path, admin_users_path, admin_user_path(@alex), admin_campsite_reimbursements_path,
      admin_reimbursement_requests_path, admin_analytics_path, admin_help_requests_path ].each do |path|
      get path
      assert_redirected_to root_path
    end
    get admin_memory_path
    assert_response :success
    post admin_memory_recordings_path, params: { hours: "ongoing" }
    get admin_memory_sample_path
    assert response.parsed_body["active"]
    patch admin_disable_memory_path, params: { recording_id: MemoryRecording.sole.id }
    assert_empty MemoryRecording.active
    patch admin_memory_limit_path, params: { amount: 2, unit: "GB" }
    assert_equal 2_000_000_000, SiteSetting.current.database_limit_bytes
    assign_role(@sam, :trip_admin)
    get admin_jobs_path
    assert_select ".admin-nav a[href=?]", admin_analytics_path
  end

  test "technical admins can inspect club defaults but cannot access individual settings or change providers or fees" do
    assign_role(@sam, :technical_admin)
    log_in_as @sam
    @alex.update!(payment_provider: "paypal", paypal_card_mode: "guest")
    get admin_payment_settings_path
    assert_select "a[href=?]", admin_individual_payment_settings_path, count: 0
    assert_select "p", text: "Club default: Stripe"
    assert_select "form[action=?]", admin_processing_fees_path, count: 0
    assert_select "form[action=?]", admin_payment_provider_path, count: 0
    get admin_individual_payment_settings_path(user_id: @alex.id)
    assert_redirected_to root_path
    assert_not_includes response.body, "Payment provider: PayPal"
    assert_select "form[action=?]", admin_user_payment_provider_path(@alex), count: 0
    before = SiteSetting.current.attributes
    assert_no_difference "PaymentProviderChange.count" do
      patch admin_processing_fees_path, params: { site_setting: { charge_member_processing_fee: "1", charge_non_member_processing_fee: "1" } }, as: :json
      assert_response :forbidden
      patch admin_payment_provider_path, params: { payment_provider: "paypal", paypal_card_mode: "guest" }, as: :json
      assert_response :forbidden
      [ "default", "stripe", "paypal" ].each do |provider|
        patch admin_user_payment_provider_path(@alex), params: { payment_provider: provider, individual: "1", paypal_card_mode: "guest", paypal_venmo_enabled: "1" }, as: :json
        assert_response :forbidden
      end
    end
    assert_equal before, SiteSetting.current.reload.attributes
    assert_equal "paypal", @alex.reload.payment_provider
    assert_not @alex.paypal_venmo_enabled?
  end

  test "technical role alone cannot waive campsite payments on addition or waitlist moves" do
    assign_role(@sam, :technical_admin)
    log_in_as @sam
    trip = trips(:yosemite)
    data = { campsite_signup: { campsite_id: campsites(:yosemite_a).id, user_id: @sam.id,
      participant_account_status: "existing", waive_payment: "1", waived_reason_type: "other", waived_reason: "Test" } }
    assert_no_difference [ "CampsiteSignup.count", "CampsiteSignupPayment.count" ] do
      post admin_trip_campsite_signups_path(trip), params: data, as: :json
      assert_response :forbidden
      patch move_to_campsite_admin_trip_campsite_signup_path(trip, 1), params: data, as: :json
      assert_response :forbidden
    end
    assign_role(@sam, :trip_admin)
    assert TripPolicy.new(@sam, trip).manage_participants?
    assert_not SiteSettingPolicy.new(@sam, SiteSetting).update_processing_fees?
  end

  test "finance has read only individual settings and cannot grant access" do
    assign_role(@sam, :finance_admin)
    log_in_as @sam
    post admin_technical_admins_path, params: { user_id: @sam.id }, as: :json
    assert_response :forbidden
    [ @sam ].each do |actor|
      log_in_as actor
      get financial_activity_admin_user_path(@sam)
      assert_select "h2", "Payment Provider"
      assert_select "form[action=?]", admin_user_payment_provider_path(@sam), count: 0
      get admin_individual_payment_settings_path
      assert_redirected_to root_path
      patch admin_user_payment_provider_path(@sam), params: { payment_provider: "stripe" }, as: :json
      assert_response :forbidden
    end
    assert_nil @sam.reload.payment_provider
  end
end

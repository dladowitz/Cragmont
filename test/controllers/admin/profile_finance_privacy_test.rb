require "test_helper"

class Admin::ProfileFinancePrivacyTest < ActionDispatch::IntegrationTest
  setup do
    @viewer = users(:sam)
    @participant = users(:alex)
    @participant.update!(payment_provider: "paypal", paypal_card_mode: "guest")
    @destination = @participant.create_payout_destination!(wallet: "venmo", identifier: "private-test-recipient", confirmed_at: Time.current)
    signup = create_campsite_signup!(campsite: campsites(:yosemite_a), user: @participant)
    signup.payments.create!(source: "stripe", status: "paid", amount_cents: 3200, stripe_payment_intent_id: "pi_profile_hidden",
      stripe_processing_fee_cents: 124, note: "Private payment note")
    signup.payments.create!(source: "paypal", status: "paid", amount_cents: 4700, paypal_processing_fee_cents: 166,
      paypal_item_description: "Private checkout item")
    log_in_as @viewer
  end

  test "role combinations without finance access cannot see account or provider data even inside transaction dialogs" do
    [ %i[super_admin], %i[trip_admin], %i[technical_admin trip_admin], %i[super_admin technical_admin] ].each do |slugs|
      @viewer.roles = slugs.map { |slug| roles(slug) }
      assert_private_profile
      assert_no_direct_access
    end
    @viewer.roles = []
    trips(:jtree).update!(campsite_coordinator: @viewer)
    assert_private_profile
    assert_no_direct_access
    @destination.destroy!
    assert_private_profile
    assert_no_direct_access
  end

  test "a technical admin alone has no direct access to individual accounts or providers" do
    assign_role(@viewer, :technical_admin)
    get financial_activity_admin_user_path(@participant)
    assert_redirected_to root_path
    get admin_user_path(@participant)
    assert_redirected_to root_path
    assert_no_direct_access
  end

  test "finance and super admins see both panels and payment sources with separate provider edit permissions" do
    trips(:jtree).update!(campsite_coordinator: @viewer)
    [ %i[finance_admin], %i[finance_admin super_admin], %i[technical_admin finance_admin], %i[platform_admin] ].each do |slugs|
      @viewer.roles = slugs.map { |slug| roles(slug) }
      get admin_user_path(@participant)
      assert_response :success
      assert_select "a[href=?]", financial_activity_admin_user_path(@participant)
      assert_not_includes response.body, @destination.identifier
      assert_select "dialog dt", text: "Source", count: 2
      assert_select "dialog dt", text: "Stripe processing fee"
      assert_select "dialog dt", text: "PayPal processing fee"
      assert_select "dialog dd", text: "Private checkout item"
      get financial_activity_admin_user_path(@participant)
      assert_response :success
      assert_select ".payout-destination-value", text: "Venmo · @private-test-recipient"
      assert_select "a[href=?]", edit_admin_user_payout_destination_path(@participant)
      assert_select "h2", text: "Payment Provider"
      assert_select "form[action=?]", admin_user_payment_provider_path(@participant), count: @viewer.platform_admin? ? 1 : 0
      get admin_individual_payment_settings_path(user_id: @participant.id)
      if @viewer.platform_admin? || @viewer.technical_admin?
        assert_response :success
        assert_select "form[action=?]", admin_user_payment_provider_path(@participant), count: @viewer.platform_admin? ? 1 : 0
      else
        assert_redirected_to root_path
      end
      unless @viewer.platform_admin?
        patch admin_user_payment_provider_path(@participant), params: { payment_provider: "stripe" }, as: :json
        assert_response :forbidden
        assert_equal "paypal", @participant.reload.payment_provider
      end
    end
    @destination.destroy!
    get financial_activity_admin_user_path(@participant)
    assert_select "p", text: "No reimbursement account set up."
  end

  private

  def assert_private_profile
    get admin_user_path(@participant)
    assert_response :success
    assert_select "dialog.transaction-details-modal", count: 2
    assert_select ".user-trip-transaction-summary strong", text: "$32.00"
    assert_select "dialog dt", text: /Source|processing fee|Net amount/, count: 0
    assert_no_financial_settings
    get financial_activity_admin_user_path(@participant)
    assert_response :success
    assert_no_financial_settings
  end

  def assert_no_financial_settings
    assert_select ".payout-destination-value, [data-controller=payment-provider]", count: 0
    assert_not_includes response.body, edit_admin_user_payout_destination_path(@participant)
    assert_not_includes response.body, admin_user_payment_provider_path(@participant)
    assert_not_includes response.body, @destination.identifier
    assert_not_includes response.body, @destination.masked_identifier
    # The global import map in <head> includes payment controller asset names.
    assert_nil css_select("body").first.to_html[/reimbursement account|payment provider|venmo|paypal|stripe|pi_profile_hidden|private checkout item|private payment note|USER_HANDLE/i]
  end

  def assert_no_direct_access
    get admin_individual_payment_settings_path(user_id: @participant.id)
    assert_redirected_to root_path
    get edit_admin_user_payout_destination_path(@participant)
    assert_redirected_to root_path
    patch admin_user_payout_destination_path(@participant), params: { payout_destination: { wallet: "venmo", identifier: "replacement" } }, as: :json
    assert_response :forbidden
    delete admin_user_payout_destination_path(@participant), as: :json
    assert_response :forbidden
    patch admin_user_payment_provider_path(@participant), params: { payment_provider: "stripe" }, as: :json
    assert_response :forbidden
    assert_equal "paypal", @participant.reload.payment_provider
    if @destination.destroyed?
      assert_nil @participant.payout_destination
    else
      assert_equal @destination.identifier, @participant.payout_destination.identifier
    end
  end
end

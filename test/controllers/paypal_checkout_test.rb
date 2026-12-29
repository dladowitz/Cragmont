require "test_helper"
require_relative "../support/paypal_payout_test_helper"

class PaypalCheckoutTest < ActionDispatch::IntegrationTest
  include PaypalPayoutTestHelper
  include ActiveJob::TestHelper

  setup do
    @user = users(:sam)
    @site = campsites(:yosemite_a)
    @site.trip.update!(first_two_nights_fee: "50", extra_night_fee: "10")
    @signup_path = trip_campsite_campsite_signup_path(@site.trip, @site)
    @url = "https://www.sandbox.paypal.com/checkoutnow?token=ORDER1"
    @captures = []
    @refunds = []
    @amount = { currency_code: "USD", value: "60.00" }
  end

  test "PayPal item uses the participant's selected stay within the campsite dates" do
    @site.trip.update!(name: "PayPal Payment Test")
    @amount[:value] = "50.00"
    checkout(arrival_date: "2026-06-13", checkout_date: "2026-06-14") do
      assert_equal "PayPal Payment Test — Campsite signup (Jun 13, 2026 to Jun 14, 2026)",
        @order_payload.dig("purchase_units", 0, "description")
    end
  end

  test "long trip names leave room for both dates in the PayPal item" do
    @site.trip.update!(name: "Yosemite " * 20)
    checkout do
      description = @order_payload.dig("purchase_units", 0, "description")
      assert_equal 127, description.length
      assert description.end_with?("... — Campsite signup (Jun 12, 2026 to Jun 15, 2026)")
    end
  end

  test "PayPal checkout includes the non-member fee once and preserves the original total" do
    SiteSetting.current.update!(charge_non_member_processing_fee: true)
    @amount[:value] = "62.68"
    @capture_fee = "2.68"
    checkout do
      assert_equal 268, @payment.pricing_snapshot["processing_fee_cents"]
      SiteSetting.current.update!(charge_non_member_processing_fee: false)
      get paypal_checkout_path("ORDER1")
      assert_select ".campsite-checkout-total", text: /\$62\.68/
      post paypal_checkout_capture_path("ORDER1"), as: :json
      assert @payment.reload.paid?
      assert_equal 6268, @payment.amount_cents
      assert_equal 268, @payment.processing_fee_cents
      assert_equal 6000, @payment.net_amount_cents
    end
  end

  test "the default and each override route new checkouts independently of payouts" do
    with_paypal_env(PAYPAL_CHECKOUT_ENABLED: "true", PAYPAL_PAYOUTS_ENABLED: "false") do
      %w[stripe paypal].each do |default|
        SiteSetting.current.update!(payment_provider: default)
        [ nil, "paypal", "stripe" ].each do |override|
          @user.payment_provider = override
          assert_equal override || default, PaymentProvider.for(@user)
        end
      end
      @user.payment_provider = "paypal"
      %w[PAYPAL_CHECKOUT_ENABLED PAYPAL_WEBHOOK_ID PAYPAL_CLIENT_ID PAYPAL_CLIENT_SECRET].each do |key|
        with_paypal_env(PAYPAL_CHECKOUT_ENABLED: "true", key => "") { assert_equal "stripe", PaymentProvider.for(@user) }
      end
      with_paypal_env(PAYPAL_ENVIRONMENT: "live") { assert_equal "stripe", PaymentProvider.for(@user) }
    end
  end

  test "disabled PayPal checkout explains the Stripe fallback for club and individual settings" do
    users(:alex).roles = [ roles(:platform_admin) ]
    log_in_as(users(:alex))
    warning = "PayPal checkout is disabled or missing a configuration (check environment variables)."
    fallback = "New payments use Stripe even when PayPal is selected."

    with_paypal_env(PAYPAL_CHECKOUT_ENABLED: "false") do
      [ admin_payment_settings_path, financial_activity_admin_user_path(@user) ].each do |path|
        get path
        assert_response :success
        assert_select "p.warning-status", text: /#{Regexp.escape(warning)}/, count: 1 do
          assert_select "br", count: 1 do |breaks|
            assert_equal warning, breaks.first.previous_sibling.text.strip
            assert_equal fallback, breaks.first.next_sibling.text.strip
          end
        end
      end
    end
  end

  test "only super admins set the default and individual overrides and changes are recorded" do
    users(:alex).roles = [ roles(:platform_admin) ]
    log_in_as(users(:alex))
    get admin_payment_settings_path
    assert_select "input#payment_provider_stripe[checked]"
    patch admin_payment_provider_path, params: { payment_provider: "paypal" }
    assert_response :bad_request
    patch admin_payment_provider_path, params: { payment_provider: "paypal", paypal_card_mode: "guest" }
    assert_redirected_to admin_payment_settings_path
    assert_equal "paypal", SiteSetting.current.payment_provider
    assert_nil PaymentProviderChange.last.user_id
    patch admin_payment_provider_path, params: { payment_provider: "default" }
    assert_response :bad_request
    finance = User.create!(first_name: "Finance", last_name: "Admin", email: "finance@example.test", password: "password")
    assign_role(finance, :finance_admin)
    log_in_as(finance)
    patch admin_payment_provider_path, params: { payment_provider: "stripe" }
    assert_equal "paypal", SiteSetting.current.payment_provider
    patch admin_user_payment_provider_path(@user), params: { payment_provider: "stripe" }
    assert_nil @user.reload.payment_provider
    assign_role(finance, :technical_admin)
    patch admin_user_payment_provider_path(@user), params: { payment_provider: "stripe" }, as: :json
    assert_response :forbidden
    assert_nil @user.reload.payment_provider
    assign_role(finance, :platform_admin)
    patch admin_user_payment_provider_path(@user), params: { payment_provider: "stripe" }
    assert_equal "stripe", @user.reload.payment_provider
    assert_equal finance.id, PaymentProviderChange.last.actor_id
    patch admin_user_payment_provider_path(@user), params: { payment_provider: "default" }
    assert_nil @user.reload.payment_provider
    log_in_as(@user)
    assert_no_difference "PaymentProviderChange.count" do
      patch admin_user_payment_provider_path(@user), params: { payment_provider: "paypal" }
    end
    assert_nil @user.reload.payment_provider
  end

  test "wallet changes are audited independently and a card type is required" do
    users(:alex).roles = [ roles(:platform_admin) ]
    log_in_as(users(:alex))
    options = { payment_provider: "paypal", paypal_card_mode: "guest" }
    patch admin_payment_provider_path, params: options
    patch admin_payment_provider_path, params: options.merge(paypal_wallet_enabled: "1")
    change = PaymentProviderChange.last
    assert_equal "guest", change.previous_paypal_card_mode
    assert_equal "guest", change.new_paypal_card_mode
    assert_not change.previous_paypal_wallet_enabled
    assert change.new_paypal_wallet_enabled
    assert SiteSetting.current.paypal_wallet_enabled?
    patch admin_payment_provider_path, params: options
    assert_not SiteSetting.current.paypal_wallet_enabled?
    [ nil, "wallet", "unknown" ].each do |mode|
      patch admin_payment_provider_path, params: options.merge(paypal_card_mode: mode, paypal_wallet_enabled: "1")
      assert_response :bad_request
    end
    assert_equal "guest", SiteSetting.current.paypal_card_mode
    assert_not SiteSetting.current.paypal_wallet_enabled?
  end

  test "advanced cards can include wallet approval for the lifetime of the order" do
    SiteSetting.current.update!(payment_provider: "paypal", paypal_card_mode: "advanced", paypal_wallet_enabled: true)
    with_paypal_env(PAYPAL_ADVANCED_CARDS_ENABLED: "true") do
      checkout do
        SiteSetting.current.update!(paypal_wallet_enabled: false)
        get paypal_checkout_path("ORDER1")
        assert_select "a[href=?]", @url, text: "Pay with PayPal"
        assert_select ".advanced-card .card-input", count: 4
        @wallet = true
        post paypal_checkout_capture_path("ORDER1"), as: :json
        assert @payment.reload.paid?
      end
    end
  end

  test "a participant can have standard cards with wallet even when the club disables wallet" do
    @user.update!(payment_provider: "paypal", paypal_card_mode: "guest", paypal_wallet_enabled: true)
    checkout do
      get paypal_checkout_path("ORDER1")
      assert_select "a[href=?]", @url, text: "Pay with PayPal"
      assert_select "paypal-basic-card-button"
    end
  end

  test "Venmo changes are validated and audited separately from wallet changes" do
    users(:alex).roles = [ roles(:platform_admin) ]
    log_in_as(users(:alex))
    options = { payment_provider: "paypal", paypal_card_mode: "guest" }
    patch admin_payment_provider_path, params: options
    patch admin_payment_provider_path, params: options.merge(paypal_venmo_enabled: "1")
    change = PaymentProviderChange.last
    assert_not change.previous_paypal_venmo_enabled
    assert change.new_paypal_venmo_enabled
    assert_not change.new_paypal_wallet_enabled
    patch admin_payment_provider_path, params: options.merge(paypal_venmo_enabled: "invalid")
    assert_response :bad_request
    assert SiteSetting.current.paypal_venmo_enabled?
    patch admin_payment_provider_path, params: options
    assert_not SiteSetting.current.paypal_venmo_enabled?
  end

  test "standard cards can include Venmo without wallet and refund the original capture" do
    SiteSetting.current.update!(payment_provider: "paypal", paypal_card_mode: "guest", paypal_venmo_enabled: true)
    checkout do
      SiteSetting.current.update!(paypal_venmo_enabled: false)
      assert_not @order_payload.key?("payment_source")
      get paypal_checkout_path("ORDER1")
      assert_select "venmo-button[hidden]"
      assert_select "paypal-basic-card-button"
      assert_select "a[href=?]", @url, count: 0
      @venmo = true
      2.times { post paypal_checkout_capture_path("ORDER1"), as: :json }
      assert @payment.reload.paid?
      assert_equal 1, @captures.size
      refund = CampsiteSignupPaymentLifecycle.refund_payment_for!(signup: @payment.campsite_signup, reason: "cancel")
      PaypalRefundJob.perform_now(refund.id)
      assert @payment.reload.refunded?
      assert_equal [ "60.00" ], @refunds
    end
  end

  test "advanced card override accepts Venmo and wallet together" do
    @user.update!(payment_provider: "paypal", paypal_card_mode: "advanced", paypal_venmo_enabled: true, paypal_wallet_enabled: true)
    with_paypal_env(PAYPAL_ADVANCED_CARDS_ENABLED: "true") do
      checkout do
        get paypal_checkout_path("ORDER1")
        assert_select "venmo-button[hidden]"
        assert_select "a[href=?]", @url
        assert_select ".advanced-card"
        @venmo = true
        PaypalCheckoutSyncJob.perform_now(@payment.id)
        assert @payment.reload.paid?
      end
    end
  end

  test "participant override without Venmo blocks Venmo capture even if enabled for the club" do
    SiteSetting.current.update!(paypal_venmo_enabled: true)
    @user.update!(payment_provider: "paypal", paypal_card_mode: "guest", paypal_wallet_enabled: true)
    checkout do
      get paypal_checkout_path("ORDER1")
      assert_select "venmo-button", count: 0
      @venmo = true
      PaypalCheckoutSyncJob.perform_now(@payment.id)
      assert_empty @captures
      assert @payment.reload.pending?
    end
  end

  test "wallet only skips the card page and is preserved when the club changes its setting" do
    SiteSetting.current.update!(payment_provider: "paypal", paypal_card_mode: "wallet")
    checkout do
      assert_equal "wallet", @payment.paypal_card_mode
      SiteSetting.current.update!(paypal_card_mode: "guest")
      get paypal_checkout_path("ORDER1")
      assert_response :success
      assert_select "a[href=?]", @url, text: "Pay with PayPal"
      assert_select "[data-controller='paypal-card'], paypal-basic-card-button, .advanced-card", count: 0
      assert_empty @captures
    end
  end

  test "a guest card override takes precedence over advanced and does not load advanced fields" do
    SiteSetting.current.update!(payment_provider: "paypal", paypal_card_mode: "advanced", paypal_wallet_enabled: true)
    @user.update!(payment_provider: "paypal", paypal_card_mode: "guest")
    with_paypal_env(PAYPAL_ADVANCED_CARDS_ENABLED: "true") do
      checkout do
        assert_not @payment.paypal_wallet_enabled?
        assert_equal "guest", @payment.paypal_card_mode
        assert @order_payload.key?("payment_source")
        get paypal_checkout_path("ORDER1")
        assert_select "paypal-basic-card-button"
        assert_select ".advanced-card", count: 0
      end
    end
  end

  test "an unavailable advanced checkout never offers another payment method" do
    SiteSetting.current.update!(payment_provider: "paypal", paypal_card_mode: "advanced")
    with_paypal_env(PAYPAL_ADVANCED_CARDS_ENABLED: "true") do
      checkout do
        ENV["PAYPAL_ADVANCED_CARDS_ENABLED"] = "false"
        get paypal_checkout_path("ORDER1")
        assert_response :success
        assert_includes response.body, "Card checkout is unavailable"
        assert_select "a[href=?]", @url, count: 0
        assert_select "[data-controller='paypal-card'], paypal-basic-card-button, .advanced-card", count: 0
      end
    end
  end

  test "advanced checkout refuses to capture a wallet approval" do
    with_paypal_env(PAYPAL_ADVANCED_CARDS_ENABLED: "true") do
      checkout do
        @wallet = true
        PaypalCheckoutSyncJob.perform_now(@payment.id)
        assert_empty @captures
        assert @payment.reload.pending?
      end
    end
  end

  test "advanced checkout creates one order with no preselected wallet and uses the actual capture fee" do
    with_paypal_env(PAYPAL_ADVANCED_CARDS_ENABLED: "true") do
      checkout do
        assert_not @order_payload.key?("payment_source")
        assert_equal paypal_checkout_return_url, @order_payload.dig("application_context", "return_url")
        get paypal_checkout_path("ORDER1")
        assert_select "a[href=?]", @url, count: 0
        assert_select ".advanced-card .card-input", count: 4
        assert_select ".advanced-card .required-marker", count: 4
        post paypal_checkout_capture_path("ORDER1"), as: :json
        assert @payment.reload.paid?
        assert_equal 190, @payment.processing_fee_cents
      end
    end
  end

  test "card checkout uses the same verified order and only its owner can capture it" do
    checkout do
      get paypal_checkout_path("ORDER1")
      assert_response :success
      assert_select "a[href=?]", @url, count: 0
      assert_select "[data-paypal-card-order-value='ORDER1'] #card-label", text: "Pay with Debit or Credit Card"
      assert_select ".campsite-checkout-total", text: /\$60.00/
      assert_not_includes response.body, ENV.fetch("PAYPAL_CLIENT_SECRET")
      users(:alex).roles = [ roles(:platform_admin) ]
      log_in_as(users(:alex))
      get paypal_checkout_path("ORDER1")
      assert_response :not_found
      post paypal_checkout_capture_path("ORDER1"), as: :json
      assert_response :not_found
      assert_empty @captures

      log_in_as(@user)
      2.times do
        post paypal_checkout_capture_path("ORDER1"), as: :json
        assert_response :success
        assert_includes response.parsed_body.fetch("location"), "checkout=success"
      end
      assert @payment.reload.paid?
      assert_equal 1, @captures.size
      get paypal_checkout_path("ORDER1")
      assert_redirected_to trip_path(@site.trip)
    end
  end

  test "checkout stays on PayPal across a toggle change, fulfills once and tracks fees" do
    checkout do
      ENV["PAYPAL_CHECKOUT_ENABLED"] = "false"
      @user.update!(payment_provider: "stripe")
      post @signup_path
      assert_redirected_to paypal_checkout_path("ORDER1")
      assert_no_difference "CampsiteSignupPayment.count" do
        2.times { get paypal_checkout_return_path(token: "ORDER1") }
      end
      assert @payment.reload.paid?
      assert @payment.campsite_signup.confirmed?
      assert_equal [ "capture-#{@payment.paypal_request_id}" ], @captures
      assert_equal 190, @payment.processing_fee_cents
      assert_equal 5810, TripRevenueSummary.call(@site.trip).total_revenue_cents
      description = @order_payload.dig("purchase_units", 0, "description")
      assert_equal description, @payment.paypal_item_description
      @site.trip.update!(name: "Renamed after checkout")
      users(:alex).roles = [ roles(:platform_admin) ]
      log_in_as(users(:alex))
      get admin_trip_path(@site.trip)
      assert_select "dt", text: "PayPal item description"
      assert_select "dd", text: description
      assert_select "button", text: "PayPal processing fees"
      get admin_trip_transactions_path(@site.trip)
      assert_select "dt", text: "PayPal processing fee"
      assert_select "dd", text: description
      @payment.update!(paypal_item_description: nil)
      get admin_trip_transactions_path(@site.trip)
      assert_select "dd", text: "Not recorded"
    end
  end

  test "approval and a forged return cannot confirm an order with a different total" do
    checkout do
      @amount[:value] = "1.00"
      get paypal_checkout_return_path(token: "ORDER1")
      assert @payment.reload.pending?
      assert_empty @captures
      assert @payment.campsite_signup.pending_payment?
    end
  end

  test "a timeout after capture holds the spot and reconciles even after expiry" do
    checkout do
      @timeout = true
      get paypal_checkout_return_path(token: "ORDER1")
      assert @payment.reload.pending?
      assert_nil @payment.checkout_url
      travel 1.hour do
        PaypalCheckoutSyncJob.perform_now(@payment.id)
        assert @payment.reload.paid?
        assert_equal 1, @captures.size
      end
    end
  end

  test "a reconciliation queued before checkout is disabled skips pending orders" do
    checkout do
      PaypalCheckoutReconciliationJob.perform_later
      ENV["PAYPAL_CHECKOUT_ENABLED"] = "false"
      assert_no_enqueued_jobs do
        perform_enqueued_jobs(only: PaypalCheckoutReconciliationJob)
      end
      assert @payment.reload.pending?
    end
  end

  test "a queued reconciliation skips pending orders after the last PayPal assignment is removed" do
    checkout do
      PaypalCheckoutReconciliationJob.perform_later
      @user.update!(payment_provider: nil)
      assert_no_enqueued_jobs do
        perform_enqueued_jobs(only: PaypalCheckoutReconciliationJob)
      end
      assert @payment.reload.pending?
    end
  end

  test "an abandoned checkout releases its spot without a capture" do
    checkout do
      travel 31.minutes do
        perform_enqueued_jobs { PaypalCheckoutReconciliationJob.perform_now }
        assert @payment.reload.expired?
        assert @payment.campsite_signup.canceled?
        assert_empty @captures
      end
    end
  end

  test "partial and automatic refunds use the original capture and reserve pending amounts" do
    checkout do
      get paypal_checkout_return_path(token: "ORDER1")
      ENV["PAYPAL_CHECKOUT_ENABLED"] = "false"
      users(:alex).roles = [ roles(:platform_admin) ]
      log_in_as(users(:alex))
      post refund_admin_trip_transaction_path(@site.trip, @payment), params: { refund: { amount: "10.00", reason: "Adjustment" } }
      refund = @payment.refunds.sole
      assert refund.pending?
      assert_no_enqueued_jobs { PaypalCheckoutReconciliationJob.perform_now }
      assert_equal 5000, @payment.reload.remaining_refundable_amount_cents
      assert_equal 5810, @payment.net_amount_cents
      2.times { PaypalRefundJob.perform_now(refund.id) }
      assert_equal 4810, @payment.reload.net_amount_cents
      assert @payment.reload.partially_refunded?
      assert_equal 1000, @payment.refunded_amount_cents
      final = CampsiteSignupPaymentLifecycle.refund_payment_for!(signup: @payment.campsite_signup, reason: "cancel")
      PaypalRefundJob.perform_now(final.id)
      assert @payment.reload.refunded?
      assert_equal [ "10.00", "50.00" ], @refunds

      get admin_trip_transactions_path(@site.trip)
      assert_select "dt", text: "Net amount" do |labels|
        assert_includes labels.map { |label| label.next_element.text.strip }, "-$1.90"
      end
    end
  end

  test "review holds are not paid until completion, and cannot be canceled or charged twice" do
    checkout do
      @capture_status = "PENDING"
      get paypal_checkout_return_path(token: "ORDER1")
      assert @payment.reload.pending?
      assert_equal "CAP1", @payment.paypal_capture_id
      delete @signup_path
      assert_match(/processing/, flash[:alert])
      assert @payment.campsite_signup.reload.pending_payment?
      @capture_status = "COMPLETED"
      PaypalCheckoutSyncJob.perform_now(@payment.id)
      assert @payment.reload.paid?
      assert_equal 1, @captures.size
    end
  end

  test "PayPal rejects the funding source and the hold is released" do
    checkout do
      @declined = true
      get paypal_checkout_return_path(token: "ORDER1")
      assert @payment.reload.expired?
      assert @payment.campsite_signup.canceled?
      assert_match(/without a confirmed payment/, flash[:alert])
    end
  end

  test "only verified approval notifications can trigger a background capture" do
    checkout do
      headers = webhook_headers
      event = { event_type: "CHECKOUT.ORDER.APPROVED", resource: { id: "ORDER1" } }.to_json
      post paypal_webhooks_path, headers: headers.except("PayPal-Transmission-Sig"), params: event
      assert_response :bad_request
      assert @payment.reload.pending?
      perform_enqueued_jobs(only: PaypalCheckoutSyncJob) do
        2.times { post paypal_webhooks_path, headers: headers, params: event }
      end
      assert @payment.reload.paid?
      assert_equal 1, @captures.size
    end
  end

  test "a canceled signup cannot capture a stale PayPal approval" do
    checkout do
      delete @signup_path
      assert @payment.reload.expired?
      get paypal_checkout_return_path(token: "ORDER1")
      assert_empty @captures
    end
  end

  test "an admin-assigned link can renew its order without changing provider" do
    checkout do
      @payment.update!(expires_at: 30.days.from_now, previous_signup_status: "confirmed")
      old_request = @payment.paypal_request_id
      travel 31.minutes do
        PaypalCheckoutSyncJob.perform_now(@payment.id)
        assert @payment.reload.pending?
        assert_nil @payment.paypal_order_id
        @user.update!(payment_provider: "stripe")
        post @signup_path
        assert_redirected_to paypal_checkout_path("ORDER1")
        assert_not_equal old_request, @payment.reload.paypal_request_id
      end
    end
  end

  test "an invalid approval link never redirects to another merchant" do
    @url = "https://www.sandbox.paypal.com.example.com/checkoutnow"
    @user.update!(payment_provider: "paypal")
    log_in_as(@user)
    with_paypal_env(PAYPAL_CHECKOUT_ENABLED: "true") do
      fake_paypal(method(:respond_to_paypal)) do
        post @signup_path, params: waiver_signature_params
        assert_redirected_to trip_path(@site.trip)
        assert CampsiteSignupPayment.paypal_source.sole.expired?
      end
    end
  end

  test "a pending refund is reconciled by ID without a second refund submission" do
    checkout do
      get paypal_checkout_return_path(token: "ORDER1")
      @refund_status = "PENDING"
      refund = CampsiteSignupPaymentLifecycle.refund_payment_for!(signup: @payment.campsite_signup, reason: "cancel")
      PaypalRefundJob.perform_now(refund.id)
      assert refund.reload.pending?
      assert_equal 0, @payment.reload.refunded_amount_cents
      assert_equal 0, @payment.remaining_refundable_amount_cents
      assert_nil CampsiteSignupPaymentLifecycle.refund_payment_for!(signup: @payment.campsite_signup, reason: "cancel")
      @refund_status = "COMPLETED"
      with_paypal_env(PAYPAL_CHECKOUT_ENABLED: "false") do
        perform_enqueued_jobs(only: PaypalRefundJob) do
          post paypal_webhooks_path, headers: webhook_headers,
            params: { event_type: "PAYMENT.REFUND.COMPLETED", resource: { id: "REF1" } }.to_json
          assert_response :ok
        end
      end
      assert @payment.reload.refunded?
      assert_equal [ "60.00" ], @refunds
    end
  end

  private

  def webhook_headers
    {
      "Content-Type" => "application/json", "PayPal-Auth-Algo" => "SHA256withRSA",
      "PayPal-Cert-Url" => "https://api-m.paypal.com/certificate",
      "PayPal-Transmission-Id" => "example-id", "PayPal-Transmission-Sig" => "example-signature",
      "PayPal-Transmission-Time" => Time.current.iso8601
    }
  end

  def checkout(**dates)
    @user.update!(payment_provider: "paypal")
    log_in_as(@user)
    with_paypal_env(PAYPAL_CHECKOUT_ENABLED: "true") do
      fake_paypal(method(:respond_to_paypal)) do
        post @signup_path, params: waiver_signature_params.deep_merge(campsite_signup: dates)
        assert_redirected_to paypal_checkout_path("ORDER1")
        @payment = CampsiteSignupPayment.find_by!(paypal_order_id: "ORDER1")
        assert @payment.paypal_source?
        yield
      end
    end
  end

  def respond_to_paypal(request)
    case request.path
    when "/v1/oauth2/token"
      [ 200, { access_token: "token", expires_in: 300 } ]
    when "/v1/notifications/verify-webhook-signature"
      [ 200, { verification_status: "SUCCESS" } ]
    when "/v2/checkout/orders"
      data = JSON.parse(request.body)
      @custom_id = data.dig("purchase_units", 0, "custom_id")
      assert_equal @amount.stringify_keys, data.dig("purchase_units", 0, "amount")
      @order_payload = data
      if data.key?("payment_source")
        assert_equal paypal_checkout_return_url, data.dig("payment_source", "paypal", "experience_context", "return_url")
      end
      [ 201, { id: "ORDER1", links: [ { rel: "payer-action", href: @url } ] } ]
    when "/v2/checkout/orders/ORDER1"
      unit = { custom_id: @custom_id, amount: @amount }
      if @captures.any?
        unit[:payments] = { captures: [ { id: "CAP1", status: @capture_status || "COMPLETED", amount: @amount,
          seller_receivable_breakdown: { paypal_fee: { currency_code: "USD", value: @capture_fee || "1.90" } } } ] }
      end
      source = @order_payload.key?("payment_source") || @wallet ? { paypal: {} } : { card: {} }
      source = { venmo: {} } if @venmo
      [ 200, { id: "ORDER1", payment_source: source, status: @captures.empty? ? "APPROVED" : "COMPLETED", purchase_units: [ unit ] } ]
    when "/v2/checkout/orders/ORDER1/capture"
      return [ 422, { details: [ { issue: "INSTRUMENT_DECLINED" } ] } ] if @declined
      @captures << request["PayPal-Request-Id"]
      raise PaypalClient::Error if @timeout
      [ 201, { id: "ORDER1", purchase_units: [ { reference_id: "default" } ] } ]
    when "/v2/payments/captures/CAP1"
      [ 200, { id: "CAP1", amount: @amount, status: @capture_status } ]
    when "/v2/payments/captures/CAP1/refund"
      amount = JSON.parse(request.body).fetch("amount")
      @refunds << amount["value"]
      [ 201, { id: "REF#{@refunds.size}", amount: amount, status: @refund_status || "COMPLETED" } ]
    when "/v2/payments/refunds/REF1"
      [ 200, { id: "REF1", amount: @amount, status: @refund_status } ]
    else
      flunk request.path
    end
  end
end

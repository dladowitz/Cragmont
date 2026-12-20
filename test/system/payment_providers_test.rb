require "application_system_test_case"
require_relative "../support/paypal_payout_test_helper"

class PaymentProvidersTest < ApplicationSystemTestCase
  include PaypalPayoutTestHelper

  RECONCILIATION_NOTE = "one shared reconciliation job that checks pending orders and refunds every 2½ minutes."

  test "technical admins see club and individual providers as read only" do
    users(:sam).roles = [ roles(:technical_admin) ]
    log_in_as users(:sam)
    [ 360, 760, 1440 ].each do |width|
      page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: width, height: 900, deviceScaleFactor: 1, mobile: width <= 760)
      visit admin_payment_settings_path
      assert_text "Club default: Stripe"
      assert_no_button "Save payment settings"
      assert_no_button "Save processing fees"
      click_link "Individual payment settings"
      find("#user_id option[value='#{users(:alex).id}']", visible: :all).select_option
      click_button "View settings"
      assert_text "Payment provider: Use club default (Stripe)"
      assert_no_selector "input[name=payment_provider]"
      assert_no_button "Save payment settings"
      assert page.evaluate_script("document.documentElement.scrollWidth <= innerWidth")
    end
  ensure
    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
  end

  test "super admins can set and clear a payment override on mobile and desktop" do
    with_paypal_env(PAYPAL_CHECKOUT_ENABLED: "true", PAYPAL_ADVANCED_CARDS_ENABLED: "true") do
      users(:alex).roles = [ roles(:platform_admin) ]
      log_in_as(users(:alex))
      visit admin_payment_settings_path
      assert_text "PayPal Sandbox is active"
      assert_no_selector ".paypal-options"
      assert_no_text RECONCILIATION_NOTE
      assert_checked_field "payment_provider_stripe"
      assert_selector ".provider-options label", normalize_ws: true, text: "Stripe 2.9% + $0.30"
      assert_selector ".provider-options label", normalize_ws: true, exact_text: "PayPal"
      assert_text "Published U.S. rates per domestic payment."
      choose "payment_provider_paypal"
      assert_text RECONCILIATION_NOTE
      assert_selector ".paypal-options label", normalize_ws: true, text: "PayPal wallet 3.49% + $0.49"
      assert_selector ".paypal-options label", normalize_ws: true, text: "Allow Venmo 3.49% + $0.49"
      assert_unchecked_field "paypal_venmo_enabled"
      assert_selector ".paypal-options label", normalize_ws: true, text: "Standard cards 3.49% + $0.49"
      assert_selector ".paypal-options label", normalize_ws: true, text: "Advanced cards 2.89% + $0.29"
      page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: 360, height: 900, deviceScaleFactor: 1, mobile: true)
      assert page.evaluate_script("document.documentElement.scrollWidth <= innerWidth")
      choose "paypal_card_mode_guest"
      check "paypal_wallet_enabled"
      check "paypal_venmo_enabled"
      click_button "Save payment settings"
      assert_checked_field "payment_provider_paypal"
      assert_text RECONCILIATION_NOTE
      assert_text "Checkout: Standard cards + PayPal wallet + Venmo"
      find("#payment_provider_stripe").send_keys(:space)
      assert_no_text RECONCILIATION_NOTE
      visit admin_user_path(users(:sam))
      assert_checked_field "payment_provider_default"
      assert_no_selector ".paypal-options"
      assert_no_text RECONCILIATION_NOTE
      choose "payment_provider_paypal"
      assert_text RECONCILIATION_NOTE
      assert_selector ".paypal-options input[type=radio]", count: 2
      assert_no_selector ".paypal-options input:checked"
      assert_not page.evaluate_script("document.querySelector('.paypal-options').form.checkValidity()")
      choose "paypal_card_mode_guest"
      find("#paypal_wallet_enabled").send_keys(:space)
      choose "paypal_card_mode_advanced"
      assert_checked_field "paypal_wallet_enabled"
      assert_unchecked_field "paypal_card_mode_guest"
      click_button "Save payment settings"
      assert_text "Checkout: Advanced cards + PayPal wallet"
      page.refresh
      assert_checked_field "payment_provider_paypal"
      assert_text RECONCILIATION_NOTE
      [ 360, 760, 1440 ].each do |width|
        page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: width, height: 900, deviceScaleFactor: 1, mobile: width <= 760)
        find(".paypal-options").evaluate_script("this.scrollIntoView({block: 'center', behavior: 'instant'})")
        assert page.evaluate_script("document.documentElement.scrollWidth <= innerWidth")
        save_screenshot(Rails.root.join("tmp/screenshots/checkout-provider-#{width}.png"))
      end
      assert_unchecked_field "paypal_venmo_enabled"
      uncheck "paypal_wallet_enabled"
      find("#paypal_venmo_enabled").send_keys(:space)
      click_button "Save payment settings"
      assert_selector "p", exact_text: "Checkout: Advanced cards + Venmo"
      assert_checked_field "paypal_venmo_enabled"
      assert_unchecked_field "paypal_wallet_enabled"
      choose "payment_provider_stripe"
      assert_no_selector ".paypal-options"
      assert_no_text RECONCILIATION_NOTE
      click_button "Save payment settings"
      assert_text "New campsite payments will use Stripe"
      assert_nil users(:sam).reload.paypal_card_mode
      choose "payment_provider_default"
      click_button "Save payment settings"
      assert_text "New campsite payments will use PayPal"
      assert_text "Checkout: Standard cards + PayPal wallet + Venmo"
      find("#payment_provider_stripe").send_keys(:space)
      assert_no_text RECONCILIATION_NOTE
      assert_nil users(:sam).reload.payment_provider
    end
  ensure
    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
  end
end

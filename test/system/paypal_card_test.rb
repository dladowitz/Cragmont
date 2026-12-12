require "application_system_test_case"
require_relative "../support/paypal_payout_test_helper"

class PaypalCardTest < ApplicationSystemTestCase
  include PaypalPayoutTestHelper

  test "card checkout respects wallet availability through errors and cancellation" do
    with_paypal_env(PAYPAL_ADVANCED_CARDS_ENABLED: "true") do
      user = users(:sam)
      signup = create_campsite_signup!(campsite: campsites(:yosemite_a), user: user)
      wallet = "https://www.sandbox.paypal.com/checkoutnow?token=ORDER1"
      payment = signup.payments.create!(source: "paypal", status: "pending", amount_cents: 6000, paypal_order_id: "ORDER1",
        paypal_card_mode: "guest", paypal_request_id: SecureRandom.uuid, paypal_environment: "sandbox", checkout_url: wallet, checkout_expires_at: 20.minutes.from_now)
      log_in_as(user)
      browser = page.driver.browser
      script = browser.execute_cdp("Page.addScriptToEvaluateOnNewDocument", source: <<~JS)
        window.paypal = { createInstance: async ({components}) => ({
          createVenmoOneTimePaymentSession: callbacks => ({
            start: async (options, order) => {
              window.venmoCallbacks = callbacks
              window.venmoOrder = (await order).orderId
              window.venmoMode = options.presentationMode
            }
          }),
          findEligibleMethods: async () => ({
            isEligible: method => method === "venmo" ? components.includes("venmo-payments") && sessionStorage.venmo === "yes" : method === (sessionStorage.method || "card")
          }),
          createCardFieldsOneTimePaymentSession: () => ({
            createCardFieldsComponent: ({type}) => document.createElement("mock-" + type),
            submit: async orderId => ({ state: window.outcome || "canceled", data: { orderId } })
          }),
          createPayPalGuestOneTimePaymentSession: async callbacks => ({
            start: async (options, order) => {
              window.cardCallbacks = callbacks
              options.targetElement.textContent = (await order).orderId
            }
          })
        }) }
      JS
      visit paypal_checkout_path("ORDER1")
      assert_no_link "Pay with PayPal", href: wallet
      assert_text "Pay with Debit or Credit Card"
      2.times do
        find("paypal-basic-card-button", visible: :all).execute_script("this.click()")
        assert_selector "paypal-basic-card-button", text: "ORDER1"
        page.execute_script("window.cardCallbacks.onCancel(); window.cardCallbacks.onComplete()")
      end

      payment.update!(paypal_wallet_enabled: true, paypal_venmo_enabled: true)
      page.refresh
      assert_text "Pay with Debit or Credit Card"
      assert_selector "venmo-button[hidden]", visible: :all
      page.execute_script("sessionStorage.venmo = 'yes'")
      page.refresh
      assert_selector "venmo-button:not([hidden])", visible: :all
      venmo = find("venmo-button", visible: :all)
      venmo.execute_script("this.click()")
      assert_selector "a[inert]", text: "Pay with PayPal"
      assert_equal "ORDER1", page.evaluate_script("window.venmoOrder")
      assert_equal "auto", page.evaluate_script("window.venmoMode")
      page.execute_script("window.venmoCallbacks.onCancel()")
      assert_selector "a:not([inert])", text: "Pay with PayPal"
      venmo.execute_script("this.click()")
      page.execute_script("window.venmoCallbacks.onError()")
      assert_text "Venmo checkout couldn’t finish"
      assert payment.reload.pending?
      page.execute_script("sessionStorage.removeItem('venmo')")
      payment.update!(paypal_venmo_enabled: false)
      page.refresh
      assert_link "Pay with PayPal", href: wallet
      find("paypal-basic-card-button", visible: :all).execute_script("this.click()")
      assert_selector "a[inert]", text: "Pay with PayPal"
      page.execute_script("window.cardCallbacks.onCancel()")
      assert_selector "a:not([inert])", text: "Pay with PayPal"
      page.execute_script("sessionStorage.method = 'none'")
      page.refresh
      assert_text "You can still pay with PayPal"
      assert_link "Pay with PayPal", href: wallet
      payment.update!(paypal_wallet_enabled: false)
      page.refresh
      assert_no_link "Pay with PayPal", href: wallet
      assert_text "Card checkout is unavailable"
      assert_no_link "Pay with PayPal"
      assert payment.reload.pending?

      payment.update!(paypal_card_mode: "advanced")
      page.refresh
      assert_no_selector "paypal-basic-card-button", visible: :all
      assert_text "Card checkout is unavailable"
      assert_no_link "Pay with PayPal"
      page.execute_script("sessionStorage.method = 'advanced_cards'")
      page.refresh
      assert_no_link "Pay with PayPal"
      assert_selector ".card-input > *", count: 4
      assert_no_selector "paypal-basic-card-button"
      click_button "Pay $60.00"
      assert_text "Card verification canceled"
      assert payment.reload.pending?
      page.execute_script("window.outcome = 'failed'")
      click_button "Pay $60.00"
      assert_text "Check your card details"
      assert payment.reload.pending?
      page.execute_script("window.outcome = 'succeeded'")
      amount = { value: "60.00", currency_code: "USD" }
      unit = { custom_id: payment.paypal_request_id, amount: amount,
        payments: { captures: [ { id: "CAP1", status: "COMPLETED", amount: amount } ] } }
      responses = {
        "/v1/oauth2/token" => { access_token: "token", expires_in: 300 },
        "/v2/checkout/orders/ORDER1" => { id: "ORDER1", status: "COMPLETED", purchase_units: [ unit ] }
      }
      fake_paypal(->(request) { [ 200, responses.fetch(request.path) ] }) do
        click_button "Pay $60.00"
        assert_current_path trip_path(signup.trip, checkout: "success")
        assert payment.reload.paid?
      end
    ensure
      browser.execute_cdp("Page.removeScriptToEvaluateOnNewDocument", identifier: script["identifier"]) if script
    end
  end
end

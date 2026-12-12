require "application_system_test_case"

class PendingSignupTest < ApplicationSystemTestCase
  test "a participant can keep or cancel a pending PayPal signup and choose another site" do
    site = campsites(:yosemite_a)
    signup = create_campsite_signup!(campsite: site, user: users(:sam), status: "pending_payment")
    payment = signup.payments.create!(source: "paypal", status: "pending", amount_cents: 6000, paypal_order_id: "ORDER1")
    log_in_as(users(:sam))
    visit trip_path(site.trip)
    assert_button "Return to payment"
    [ 1440, 760, 360 ].each do |width|
      page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: width, height: 850, deviceScaleFactor: 1, mobile: width <= 760)
      find(".pending-signup-actions").evaluate_script("this.scrollIntoView({block: 'center', behavior: 'instant'})")
      assert page.evaluate_script("document.documentElement.scrollWidth <= innerWidth")
      save_screenshot(Rails.root.join("tmp/screenshots/pending-signup-#{width}.png"))
    end
    click_button "Cancel signup"
    within "dialog[open]" do
      assert_text "This releases all spots"
      click_button "Keep signup"
    end
    assert_no_selector "dialog[open]"
    assert payment.reload.pending?
    find_button("Cancel signup").send_keys(:enter)
    within("dialog[open]") { click_button "Cancel signup" }
    assert_button "Sign up for this campsite", minimum: 2
    assert_no_button "Return to payment"
    assert signup.reload.canceled?
    assert payment.reload.expired?
  ensure
    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
  end
end

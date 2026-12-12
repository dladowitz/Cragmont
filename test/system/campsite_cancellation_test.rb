require "application_system_test_case"

class CampsiteCancellationTest < ApplicationSystemTestCase
  test "participants see their refund before confirming and its status after cancellation" do
    site = campsites(:yosemite_a)
    arrival = Date.current + 7
    site.trip.update!(start_date: arrival, end_date: arrival + 3)
    site.trip.campsites.each { |campsite| campsite.update!(arrival_date: arrival, checkout_date: arrival + 3) }
    site.reload
    signup = create_campsite_signup!(campsite: site, user: users(:sam))
    signup.payments.create!(source: "paypal", status: "paid", amount_cents: 3159, paypal_capture_id: "CAP1", paid_at: Time.current)
    log_in_as(users(:sam))
    visit trip_path(site.trip)
    click_button "Remove me from this campsite"
    within "dialog[open]" do
      assert_text "If you cancel now, you’ll receive a $31.59 refund."
      [ 1440, 760, 360 ].each do |width|
        page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: width, height: 850, deviceScaleFactor: 1, mobile: width <= 760)
        assert find(".cancellation-outcome").evaluate_script("this.scrollWidth <= this.clientWidth")
        save_screenshot(Rails.root.join("tmp/screenshots/refund-outcome-#{width}.png"))
      end
      find_button("Keep my spot").send_keys(:enter)
    end
    assert_no_selector "dialog[open]"
    assert signup.reload.confirmed?
    click_button "Remove me from this campsite"
    within("dialog[open]") { click_button "Remove me from this campsite" }
    assert_text "Your $31.59 refund has been requested."
    assert signup.reload.canceled?
  ensure
    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
  end
end

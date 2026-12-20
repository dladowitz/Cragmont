require "application_system_test_case"

class CampsiteProcessingFeesTest < ApplicationSystemTestCase
  setup do
    @site = campsites(:yosemite_a)
    @site.trip.update!(first_two_nights_fee: "30", extra_night_fee: "10")
  end

  test "member waiver and enabled fee are shown in the signup total" do
    users(:alex).roles = [ roles(:platform_admin) ]
    log_in_as(users(:alex))
    open_signup
    assert_text "Waived because you’re a Cragmont member."
    assert_text "Total: $30.00"
    visit admin_payment_settings_path
    check "site_setting_charge_member_processing_fee"
    click_button "Save processing fees"
    assert_text "Processing fees saved"
    open_signup
    assert_selector "dialog[open] .signup-processing-fee small", exact_text: "What we pay"
    assert_text "$1.59"
    assert_text "Total: $31.59"
    assert_no_text "Waived"
    [ 1440, 760, 360 ].each do |width|
      page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: width, height: 900, deviceScaleFactor: 1, mobile: width <= 760)
      find("dialog[open] .payment-due-section").evaluate_script("this.scrollIntoView({block: 'center', behavior: 'instant'})")
      assert find("dialog[open]").evaluate_script("this.scrollWidth <= this.clientWidth")
      save_screenshot(Rails.root.join("tmp/screenshots/processing-fee-#{width}.png"))
    end
    find("dialog[open] input[name='campsite_signup[with_guests]']").check
    assert_text "Total: $62.68"
    assert_equal "6268", find("dialog[open] input[name=displayed_total_cents]", visible: :all).value
  ensure
    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
  end

  test "non-member waiver explains the unchanged total" do
    log_in_as(users(:sam))
    open_signup
    assert_text "Because Cragmont is a good belay partner"
    assert_text "Total: $30.00"
    SiteSetting.current.update!(charge_non_member_processing_fee: true)
    open_signup
    assert_text "Total: $31.59"
    find("dialog[open] input[name='campsite_signup[checkout_date]']").execute_script(
      "this.value = arguments[0]; this.dispatchEvent(new Event('input', { bubbles: true }))", @site.checkout_date.iso8601)
    assert_text "Total: $41.95"
    assert_no_text "Because Cragmont is a good belay partner"
  end

  private

  def open_signup
    visit trip_path(@site.trip)
    within("#campsite-#{@site.id}") { click_button "Sign up for this campsite" }
    find("dialog[open] input[name='campsite_signup[checkout_date]']").execute_script(
      "this.value = arguments[0]; this.dispatchEvent(new Event('input', { bubbles: true }))", (@site.arrival_date + 1.day).iso8601)
  end
end

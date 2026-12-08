require "application_system_test_case"
require_relative "../support/paypal_payout_test_helper"

class CampsitePayoutLayoutTest < ApplicationSystemTestCase
  test "a member can confirm a destination and finance can read the exact payout on narrow screens" do
    campsite = campsites(:yosemite_a)
    campsite.update!(registration_fee: "84.25")
    identifier = "#{'a' * 54}@#{'b' * 49}.example"
    log_in_as(users(:alex))

    with_paypal_env do
      resize(360)
      visit edit_profile_payout_destination_path
      select "PayPal", from: "Payment method"
      fill_in "Venmo @handle or PayPal email", with: identifier
      find_field("I checked that this account is mine.", exact: false).send_keys(:space)
      assert_checked_field "I checked that this account is mine.", exact: false
      click_button "Confirm destination"
      assert_current_path profile_path
      assert_text "Manage payout destination"
      assert_no_text identifier

      visit admin_campsite_reimbursements_path
      click_link "Review payout"
      assert_text identifier
      [ 360, 760, 1440 ].each do |width|
        resize(width)
        assert_button "Send $84.25"
        assert_link "Cancel"
        assert_operator page.evaluate_script("document.documentElement.scrollWidth - innerWidth"), :<=, 0
      end
      click_link "Cancel"
      assert_current_path admin_campsite_reimbursements_path, ignore_query: true
      assert_nil campsite.reload.reimbursement_attempt
    end
  ensure
    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
  end

  include PaypalPayoutTestHelper

  private

  def resize(width)
    page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: width, height: 900, deviceScaleFactor: 1, mobile: false)
  end
end

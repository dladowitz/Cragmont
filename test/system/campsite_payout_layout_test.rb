require "application_system_test_case"
require_relative "../support/paypal_payout_test_helper"

class CampsitePayoutLayoutTest < ApplicationSystemTestCase
  test "the payout destination form stays in one column at every width" do
    member = users(:alex)
    member.create_payout_destination!(wallet: "venmo", identifier: "@cragmont-test", confirmed_at: Time.current)
    log_in_as(member)
    visit edit_profile_payout_destination_path
    assert_checked_field "Venmo"

    [ 360, 760, 1440 ].each do |width|
      resize(width)
      controls = [
        *all(".payout-wallet-options label", count: 2),
        find_field("Venmo @handle or PayPal email"),
        find_field("I checked that this account is mine.", exact: false),
        find_button("Confirm destination"),
        find_link("Cancel"),
        find_button("Remove payout destination")
      ]
      rects = page.evaluate_script("Array.from(arguments, element => element.getBoundingClientRect().toJSON())", *controls)
      rects.each_cons(2) do |above, below|
        assert_in_delta above.fetch("left"), below.fetch("left"), 1, "Controls align at #{width}px"
        assert_operator above.fetch("bottom"), :<=, below.fetch("top"), "Controls stack at #{width}px"
      end
      consent_text = find(".checkbox-field span", text: /I checked that this account is mine/)
      first_line_center = page.evaluate_script(<<~JS, consent_text)
        arguments[0].getBoundingClientRect().top + parseFloat(getComputedStyle(arguments[0]).lineHeight) / 2
      JS
      rects.first(2).each { |option| assert_operator option.fetch("height"), :>=, 44 }
      checkbox = rects.fetch(3)
      assert_in_delta first_line_center, checkbox.fetch("top") + checkbox.fetch("height") / 2, 1
      assert_operator page.evaluate_script("document.documentElement.scrollWidth - innerWidth"), :<=, 0
    end

    find_field("Venmo").send_keys(:arrow_down)
    assert_checked_field "PayPal"
    find(".checkbox-field span", text: /I checked that this account is mine/).click
    assert_checked_field "I checked that this account is mine.", exact: false
  ensure
    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
  end

  test "a rejected Venmo handle shows an inline error and can be corrected" do
    log_in_as(users(:alex))
    visit edit_profile_payout_destination_path
    choose "Venmo"
    fill_in "Venmo @handle or PayPal email", with: "cragmont-test"
    find_field("I checked that this account is mine.", exact: false).send_keys(:space)
    click_button "Confirm destination"

    assert_selector ".field #payout-identifier-error", text: "Enter a Venmo handle starting with @, like @ahonnold."
    assert_no_selector ".payout-destination-panel .form-errors"
    assert_field "Venmo @handle or PayPal email", with: "cragmont-test"
    assert_checked_field "Venmo"
    [ 360, 760, 1440 ].each do |width|
      resize(width)
      assert_operator page.evaluate_script("document.documentElement.scrollWidth - innerWidth"), :<=, 0
    end

    fill_in "Venmo @handle or PayPal email", with: "@cragmont-test"
    find_field("I checked that this account is mine.", exact: false).send_keys(:space)
    click_button "Confirm destination"
    assert_current_path profile_path
    assert_equal "@cragmont-test", users(:alex).payout_destination.identifier
  ensure
    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
  end

  test "a member can confirm a destination and finance can read the exact payout on narrow screens" do
    campsite = campsites(:yosemite_a)
    campsite.update!(registration_fee: "84.25")
    identifier = "#{'a' * 54}@#{'b' * 49}.example"
    log_in_as(users(:alex))

    with_paypal_env do
      resize(360)
      visit edit_profile_payout_destination_path
      find(".payout-wallet-options label", exact_text: "PayPal").click
      assert_checked_field "PayPal"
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

require "application_system_test_case"
require_relative "../support/paypal_payout_test_helper"

class CampsitePayoutLayoutTest < ApplicationSystemTestCase
  test "request details open the linked campsite payout history on desktop and mobile" do
    site = campsites(:yosemite_a)
    users(:alex).reimbursement_requests.create!(campground: campgrounds(:hidden_valley), campsite: site,
      arrival_date: site.arrival_date, checkout_date: site.checkout_date, fees_paid: "100", status: "paid")
    site.create_campsite_reimbursement!.attempts.create!(source: "paypal", method: "paypal", status: "succeeded",
      amount_cents: 10_000, paypal_environment: "sandbox", completed_at: Time.current,
      destination_identifier: "receipt@example.test", provider_batch_id: "TESTBATCH123",
      trip_name: site.trip.name, site_label: "Upper Pines site A12")
    users(:alex).roles = [ roles(:platform_admin) ]
    log_in_as(users(:alex))
    [ 1440, 360 ].each do |width|
      resize(width)
      visit admin_reimbursement_requests_path(status: "paid")
      details = find_button("Reimbursement Details")
      assert_operator details.native.rect.y, :>, find_link("View Campsite Details").native.rect.y
      assert_no_text "receipt@example.test"
      details.click
      within "dialog[open]" do
        assert_text "Campsite reimbursement"
        assert_text "Payout details"
        assert_text "receipt@example.test"
        assert_text "TESTBATCH123"
        assert_text "$100.00"
        assert_operator find(".signup-modal-content").evaluate_script("this.scrollWidth - this.clientWidth"), :<=, 0
        click_button "Close"
      end
      assert_no_selector "dialog[open]"
      assert_current_path admin_reimbursement_requests_path(status: "paid")
    end
  ensure
    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
  end

  test "the account menu opens Reimbursements on desktop and mobile" do
    log_in_as(users(:sam))
    [ 1440, 360 ].each do |width|
      resize(width)
      visit profile_path
      find("label.public-nav-toggle").click if width <= 980
      find(".account-nav summary").click
      within ".account-nav" do
        assert_equal [ "Profile", "Reimbursements", "Log out" ], all("a, button").map(&:text)
        click_link "Reimbursements"
      end
      assert_current_path reimbursements_path
      assert_selector "h1", exact_text: "Reimbursements"
      assert_operator page.evaluate_script("document.documentElement.scrollWidth - innerWidth"), :<=, 0
      click_link "Manage reimbursement account"
      click_link "Cancel"
      assert_current_path reimbursements_path
    end
  ensure
    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
  end

  test "parking and reimbursement share a row below confirmed participants on wide screens" do
    campsite = campsites(:yosemite_a)
    registrant = users(:alex)
    destination = registrant.create_payout_destination!(wallet: "venmo",
      identifier: "long-handle" * 5, confirmed_at: Time.current)
    campsite.update!(registration_fee: "100", registered_by: registrant)
    campsite.create_campsite_reimbursement!.attempts.create!(source: "paypal", method: "venmo", status: "failed",
      amount_cents: 10_000, paypal_environment: "sandbox", venmo_recipient_type: "PHONE",
      destination_identifier: "+14155550123",
      trip_name: campsite.trip.name, site_label: "Upper Pines site A12", failure_code: "VALIDATION_ERROR",
      provider_debug_id: "TESTPAYPALREFERENCE")
    users(:alex).roles = [ roles(:platform_admin) ]
    log_in_as(users(:alex))

    with_paypal_env do
      visit admin_trip_path(campsite.trip)
      card = find("#admin-campsite-#{campsite.id}")
      participant_groups = card.find(":scope > .campsite-participant-groups:last-child")
      reimbursement = participant_groups.find(":scope > .campsite-fee-summary")
      signup_mode = participant_groups.find(":scope > .campsite-signup-mode:last-child")
      reimbursement.assert_selector "h4", text: "Campsite Registration & Reimbursements"
      heading = reimbursement.find("h4")
      participants = participant_groups.find(".confirmed-signups-section")
      parking = participant_groups.find(".admin-campsite-parking-section")
      %w[background-color border-top-color border-top-left-radius].each do |property|
        assert_equal participants.native.css_value(property), reimbursement.native.css_value(property)
      end
      participant_heading = participants.find("h4")
      assert_equal participant_heading.native.css_value("font-size"), heading.native.css_value("font-size")
      assert_equal participant_heading.native.css_value("color"), heading.native.css_value("color")
      assert_selector ".payout-destination-value", text: "Venmo · #{destination.identifier}"
      reimbursement.assert_text "•••-•••-0123"
      assert_no_text "+14155550123"
      assert_text PaypalPayoutsClient::VENMO_SANDBOX_MESSAGE, count: 1
      [ 320, 760, 761, 1280, 1440 ].each do |width|
        resize(width)
        record = reimbursement.find_button("Record manual reimbursement")
        assert_in_delta heading.native.rect.x, record.native.rect.x, 1
        assert_operator participants.native.rect.y + participants.native.rect.height, :<=, parking.native.rect.y
        assert_operator reimbursement.native.rect.y + reimbursement.native.rect.height, :<=, signup_mode.native.rect.y
        assert_in_delta parking.native.rect.width, signup_mode.native.rect.width, 1
        assert_in_delta parking.native.rect.x, signup_mode.native.rect.x, 1
        assert_operator reimbursement.evaluate_script("this.scrollWidth - this.clientWidth"), :<=, 0
        assert_operator parking.evaluate_script("this.scrollWidth - this.clientWidth"), :<=, 0
        %w[top right bottom left].each do |side|
          assert_equal "1px", reimbursement.native.css_value("border-#{side}-width")
        end
        if width <= 760
          assert_operator parking.native.rect.y + parking.native.rect.height, :<=, reimbursement.native.rect.y
          assert_in_delta parking.native.rect.x, reimbursement.native.rect.x, 1
          details = reimbursement.find(".campsite-reimbursement-details")
          content_width = reimbursement.evaluate_script("this.clientWidth") -
            reimbursement.native.css_value("padding-left").to_f - reimbursement.native.css_value("padding-right").to_f
          assert_in_delta content_width, details.native.rect.width, 1
        else
          assert_in_delta parking.native.rect.y, reimbursement.native.rect.y, 1
          assert_in_delta parking.native.rect.width, reimbursement.native.rect.width, 1
          assert_operator parking.native.rect.x + parking.native.rect.width, :<, reimbursement.native.rect.x
        end
        assert_operator page.evaluate_script("document.documentElement.scrollWidth - innerWidth"), :<=, 0
      end

      reimbursement.click_button "Record manual reimbursement"
      within "dialog[open]" do
        assert_selector "dt", exact_text: "Reserved by"
        click_button "Cancel"
      end
      reimbursement.click_button "Failed", exact: true
      within "dialog[open]" do
        assert_text "VALIDATION_ERROR"
        assert_text "TESTPAYPALREFERENCE"
        assert_selector "dd.payout-destination-value", exact_text: "+14155550123"
        click_button "Close"
      end

      completed_at = Time.current
      campsite.campsite_reimbursement.attempts.create!(source: "paypal", method: "paypal", status: "succeeded",
        amount_cents: 10_000, trip_name: campsite.trip.name, site_label: "Upper Pines site A12",
        destination_identifier: "payout-recipient@example.com", provider_transaction_id: "TEST-PAYOUT-TRANSACTION",
        completed_at: completed_at)
      visit admin_trip_path(campsite.trip)
      assert_no_text "payout-recipient@example.com"
      within "#admin-campsite-#{campsite.id} .campsite-fee-summary" do
        click_button PacificTime.date(completed_at).strftime("%b %-d, %Y")
      end
      within "dialog[open]" do
        assert_no_link "Reimbursement history"
        assert_text "PayPal - Via Site"
        assert_text "payout-recipient@example.com"
        assert_text "TEST-PAYOUT-TRANSACTION"
        assert_text "Previous attempt · Failed"
        assert_text "TESTPAYPALREFERENCE"
        assert_selector "dd.payout-destination-value", exact_text: "+14155550123"
        [ 360, 760, 1440 ].each do |width|
          resize(width)
          assert_operator find(".signup-modal-content").evaluate_script("this.scrollWidth - this.clientWidth"), :<=, 0
        end
        click_button "Close"
      end
      assert_current_path admin_trip_path(campsite.trip)
    end
  ensure
    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
  end

  test "the payout destination form stays in one column at every width" do
    member = users(:alex)
    member.create_payout_destination!(wallet: "venmo", identifier: "cragmont-test", confirmed_at: Time.current)
    log_in_as(member)
    visit edit_profile_payout_destination_path
    assert_checked_field "Venmo"

    [ 360, 760, 1440 ].each do |width|
      resize(width)
      controls = [
        *all(".payout-wallet-options label", count: 2),
        find_field("Venmo recipient type"),
        find_field("Payout destination"),
        find_field("I confirm this is the correct account.", exact: false),
        find_button("Confirm destination"),
        find_link("Cancel"),
        find_button("Remove payout destination")
      ]
      rects = page.evaluate_script("Array.from(arguments, element => element.getBoundingClientRect().toJSON())", *controls)
      rects.each_cons(2) do |above, below|
        assert_in_delta above.fetch("left"), below.fetch("left"), 1, "Controls align at #{width}px"
        assert_operator above.fetch("bottom"), :<=, below.fetch("top"), "Controls stack at #{width}px"
      end
      consent_text = find(".checkbox-field span", text: /I confirm this is the correct account/)
      first_line_center = page.evaluate_script(<<~JS, consent_text)
        arguments[0].getBoundingClientRect().top + parseFloat(getComputedStyle(arguments[0]).lineHeight) / 2
      JS
      rects.first(2).each { |option| assert_operator option.fetch("height"), :>=, 44 }
      checkbox = rects.fetch(4)
      assert_in_delta first_line_center, checkbox.fetch("top") + checkbox.fetch("height") / 2, 1
      assert_operator page.evaluate_script("document.documentElement.scrollWidth - innerWidth"), :<=, 0
    end

    find_field("Venmo").send_keys(:arrow_down)
    assert_checked_field "PayPal"
    assert_no_field "Venmo recipient type"
    assert_selector :select, "PayPal recipient type", selected: "Email address"
    find(".checkbox-field span", text: /I confirm this is the correct account/).click
    assert_checked_field "I confirm this is the correct account.", exact: false
  ensure
    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
  end

  test "a member can save the phone number on their PayPal account" do
    users(:alex).roles = [ roles(:platform_admin) ]
    log_in_as(users(:alex))
    with_paypal_env do
      visit edit_profile_payout_destination_path
      choose "Venmo"
      venmo_types = { "Handle" => "ahonnold", "Email address" => "ahonnold@gmail.com", "US mobile number" => "4086661111" }
      assert_selector :select, "Venmo recipient type", options: venmo_types.keys, selected: "Handle"
      venmo_types.each do |type, example|
        select type, from: "Venmo recipient type"
        assert_field "Payout destination", placeholder: example, with: ""
        assert_selector "#payout-venmo-sandbox-warning", exact_text: "Venmo payouts are not supported in Sandbox mode. Use a PayPal account instead"
      end
      select "Handle", from: "Venmo recipient type"
      assert_field "Payout destination", placeholder: "ahonnold", with: ""
      choose "PayPal"
      assert_field "Payout destination", placeholder: "ahonnold@gmail.com", with: ""
      assert_selector :select, "PayPal recipient type", options: [ "Email address", "Phone number" ], selected: "Email address"
      assert_no_selector ".payout-sandbox-warning"
      select "Phone number", from: "PayPal recipient type"
      assert_field "Payout destination", placeholder: "4086661111", with: ""
      assert_selector "#payout-paypal-sandbox-warning", exact_text: "Phone payouts are not supported in Sandbox mode. Use an email address instead"
      fill_in "Payout destination", with: "(415) 555-0123"
      check "I confirm this is the correct account.", exact: false
      click_button "Confirm destination"

      assert_current_path reimbursements_path
      destination = users(:alex).payout_destination
      assert_equal [ "PHONE", "+14155550123" ], [ destination.recipient_type, destination.identifier ]
      click_link "Manage reimbursement account"
      assert_selector :select, "PayPal recipient type", selected: "Phone number"
      assert_selector "#payout-paypal-sandbox-warning"
    end
    with_paypal_env(PAYPAL_ENVIRONMENT: "live") do
      visit edit_profile_payout_destination_path
      assert_selector :select, "PayPal recipient type", options: [ "Email address", "Phone number" ]
      assert_no_selector ".payout-sandbox-warning", visible: :all
    end
  end

  test "a rejected Venmo handle shows an inline error and can be corrected" do
    users(:alex).roles = [ roles(:platform_admin) ]
    log_in_as(users(:alex))
    visit edit_profile_payout_destination_path
    choose "Venmo"
    assert_text "Enter your Venmo handle without the @ symbol"
    fill_in "Payout destination", with: "@cragmont-test"
    find_field("I confirm this is the correct account.", exact: false).send_keys(:space)
    click_button "Confirm destination"

    assert_selector ".field #payout-identifier-error", text: "Enter your Venmo handle without the @ symbol, like ahonnold."
    assert_no_selector ".payout-destination-panel .form-errors"
    assert_field "Payout destination", with: "@cragmont-test"
    assert_checked_field "Venmo"
    assert_checked_field "I confirm this is the correct account.", exact: false
    [ 360, 760, 1440 ].each do |width|
      resize(width)
      assert_operator page.evaluate_script("document.documentElement.scrollWidth - innerWidth"), :<=, 0
    end

    select "US mobile number", from: "Venmo recipient type"
    fill_in "Payout destination", with: "(415) 555-0123"
    click_button "Confirm destination"
    assert_current_path reimbursements_path
    destination = users(:alex).payout_destination
    assert_equal [ "PHONE", "+14155550123" ], [ destination.venmo_recipient_type, destination.identifier ]
  ensure
    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
  end

  test "a member can confirm a destination and finance can read the exact payout on narrow screens" do
    campsite = campsites(:yosemite_a)
    campsite.update!(registration_fee: "84.25")
    identifier = "#{'a' * 54}@#{'b' * 49}.example"
    users(:alex).roles = [ roles(:platform_admin) ]
    log_in_as(users(:alex))

    with_paypal_env do
      resize(360)
      visit edit_profile_payout_destination_path
      find(".payout-wallet-options label", exact_text: "PayPal").click
      assert_checked_field "PayPal"
      fill_in "Payout destination", with: identifier
      find_field("I confirm this is the correct account.", exact: false).send_keys(:space)
      assert_checked_field "I confirm this is the correct account.", exact: false
      click_button "Confirm destination"
      assert_current_path reimbursements_path
      assert_selector "h2", exact_text: "Reimbursement Account"
      assert_link "Manage reimbursement account", href: edit_profile_payout_destination_path
      assert_selector ".payout-destination-value", text: identifier
      assert_operator page.evaluate_script("document.documentElement.scrollWidth - innerWidth"), :<=, 0

      visit admin_trip_path(campsite.trip)
      within "#admin-campsite-#{campsite.id} .campsite-fee-summary" do
        [ 360, 760, 1440 ].each do |width|
          resize(width)
          review = find("a.button.secondary", text: "Review & Send Reimbursement")
          record = find("button.button.secondary", text: "Record manual reimbursement")
          assert_in_delta find("h4").native.rect.x, review.native.rect.x, 1
          assert_in_delta review.native.rect.x, record.native.rect.x, 1
          assert_in_delta review.native.rect.width, record.native.rect.width, 1
          assert_operator review.native.rect.y + review.native.rect.height, :<, record.native.rect.y
          assert_equal record.native.css_value("font-size"), review.native.css_value("font-size")
          [ review, record ].each do |action|
            assert_equal "36px", action.native.css_value("min-height")
            assert_includes 36..50, action.native.rect.height, "Button height at #{width}px"
            assert_operator action.evaluate_script("this.scrollWidth"), :<=, action.evaluate_script("this.clientWidth")
          end
          assert_operator page.evaluate_script("document.documentElement.scrollWidth - innerWidth"), :<=, 0
        end
        click_link "Review & Send Reimbursement"
      end
      assert_button "Send $84.25"
      click_link "Cancel"
      assert_current_path admin_trip_path(campsite.trip)

      visit admin_campsite_reimbursements_path
      assert_no_text identifier
      within "#campsite-reimbursement-#{campsite.id}" do
        [ 360, 760, 1440 ].each do |width|
          resize(width)
          review = find("a.button.secondary", text: "Review & Send Reimbursement")
          record = find("button.button.secondary", text: "Record manual reimbursement")
          [ review, record ].each do |action|
            if width <= 760
              assert_operator action.native.rect.height, :>=, 44
            else
              assert_equal 36, action.native.rect.height
            end
            assert_operator action.evaluate_script("this.scrollWidth"), :<=, action.evaluate_script("this.clientWidth")
          end
          assert_in_delta review.native.rect.width, record.native.rect.width, 1
          assert_operator review.native.rect.y + review.native.rect.height, :<, record.native.rect.y
          assert_operator page.evaluate_script("document.documentElement.scrollWidth - innerWidth"), :<=, 0
        end
        click_link "Review & Send Reimbursement"
      end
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

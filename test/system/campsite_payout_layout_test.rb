require "application_system_test_case"
require_relative "../support/paypal_payout_test_helper"

class CampsitePayoutLayoutTest < ApplicationSystemTestCase
  test "finance can cancel and deny a linked pending campsite on desktop and phone" do
    admin = users(:alex)
    admin.roles = [ roles(:platform_admin) ]
    member = users(:sam)
    site = campsites(:yosemite_a)
    site.update!(registered_by: member, registration_fee: "80")
    record = member.reimbursement_requests.create!(campground: site.campground, campsite: site,
      campsite_number: site.site_number, registration_number: "REG-11",
      receipts: [ { io: File.open(Rails.root.join("public/icon.png")), filename: "example.png" } ], fees_paid: "80",
      arrival_date: site.arrival_date, checkout_date: site.checkout_date,
      field_confirmations: ReimbursementRequest::REVIEW_FIELDS.index_with { admin.id })
    log_in_as admin
    visit edit_admin_reimbursement_request_path(record)
    [ 1440, 760, 360, 320 ].each do |width|
      resize(width)
      assert_link "Trip", exact: true, href: admin_trip_path(site.trip, anchor: "admin-campsite-#{site.id}")
      assert_no_link "View Trip"
      assert_button "Record manual reimbursement"
      assert_selector ".finance-secondary-actions button:disabled", text: /Automated payouts/
      find_button("Deny Reimbursement").send_keys(:enter)
      within "dialog[open]" do
        assert_text "The campsite will stay on the trip."
        assert_selector "label[for=denial_reason] .required-marker"
        assert_selector "textarea[required]:focus"
        assert find(".confirmation-modal-content").evaluate_script("this.scrollWidth <= this.clientWidth")
        click_button "Cancel"
      end
      assert record.reload.pending?
      assert page.evaluate_script("document.documentElement.scrollWidth <= innerWidth")
    end
    click_button "Deny Reimbursement"
    fill_in "Denial reason", with: "Duplicate expense."
    click_button "Confirm Denial"
    assert_current_path admin_reimbursement_requests_path
    assert record.reload.denied?
    assert_equal site, record.campsite
    visit edit_admin_reimbursement_request_path(record)
    assert_text "Duplicate expense."
    assert_no_button "Deny Reimbursement"
    assert_no_button "Record manual reimbursement"
    assert_link "Trip", exact: true
  ensure
    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
  end

  test "request details open the linked campsite payout history on desktop and mobile" do
    site = campsites(:yosemite_a)
    request = users(:alex).reimbursement_requests.create!(campground: campgrounds(:hidden_valley), campsite: site,
      last_confirmed_by: users(:sam), campsite_created_by: users(:alex),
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
      assert_no_button "Reimbursement Details"
      click_link "View details", exact: true
      trip = find_link("Trip", exact: true, href: admin_trip_path(site.trip, anchor: "admin-campsite-#{site.id}"))
      information = find(".finance-reservation > section:first-child dl")
      status = information.find(".finance-request-status").native.rect
      assert_selector ".campsite-recorder dt", text: "Recorded by"
      assert_selector ".campsite-recorder dd", text: "PayPal (automatic)"
      assert page.evaluate_script("document.documentElement.scrollWidth <= innerWidth")
      confirmed, added = information.all(".finance-attribution", count: 2)
      assert_equal [ "Confirmed by", "Added to Trip by" ], [ confirmed, added ].map { |row| row.find("dt").text }
      assert_equal [ users(:sam).full_name, users(:alex).full_name ], [ confirmed, added ].map { |row| row.find("dd").text }
      assert_in_delta 40, confirmed.native.rect.y - (status.y + status.height), 1
      assert_in_delta 8, added.native.rect.y - (confirmed.native.rect.y + confirmed.native.rect.height), 1
      assert_no_selector ".finance-reservation-receipts ~ .confirmation-admins"
      payment = find(".finance-payment")
      assert_no_link "View Trip"
      assert_equal [ "Trip" ], added.all("a").map(&:text)
      assert_equal trip, added.find("dt a")
      if width > 760
        assert_operator trip.native.rect.x + trip.native.rect.width, :<, payment.native.rect.x
      else
        assert_operator trip.native.rect.y + trip.native.rect.height, :<, payment.native.rect.y
      end
      assert_operator trip.native.rect.y, :<, find(".finance-reservation-receipts").native.rect.y
      details = find_button("Reimbursement Details")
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
      click_link "Back to requests"
      assert_current_path admin_reimbursement_requests_path(status: "paid", page: 1)
    end
    request.update!(campsite_created_by: nil)
    visit edit_admin_reimbursement_request_path(request)
    [ 1440, 360 ].each do |width|
      resize(width)
      assert_selector ".finance-attribution + .finance-attribution dt", exact_text: "Added to Trip by"
      assert_selector ".finance-attribution + .finance-attribution dd", exact_text: "Not recorded"
      assert_no_text "Not yet added"
    end
  ensure
    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
  end

  test "My Finances opens Reimbursements on desktop and mobile" do
    log_in_as(users(:sam))
    [ 1440, 360 ].each do |width|
      resize(width)
      visit profile_path
      find("label.public-nav-toggle").click if width <= 760
      find(".account-nav summary").click
      within ".account-nav" do
        assert_equal [ "Profile", "Log out" ], all("a, button").map(&:text)
      end
      find(".my-finances-nav summary").click
      within ".my-finances-nav" do
        assert_equal [ "Campsite reservations", "Reimbursements" ], all("a").map(&:text)
        click_link "Reimbursements"
      end
      assert_current_path reimbursements_path
      assert_selector "h1", exact_text: "Reimbursements"
      assert_operator page.evaluate_script("document.documentElement.scrollWidth - innerWidth"), :<=, 0
      click_link "Add reimbursement account"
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
      assert_selector ".payout-destination-value", text: "Venmo · #{destination.display_identifier}"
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
        find_field("Venmo handle"),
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
      checkbox = rects.fetch(3)
      assert_in_delta first_line_center, checkbox.fetch("top") + checkbox.fetch("height") / 2, 1
      assert_operator page.evaluate_script("document.documentElement.scrollWidth - innerWidth"), :<=, 0
    end

    find_field("Venmo").send_keys(:arrow_down)
    assert_checked_field "PayPal"
    assert_no_field "Venmo recipient type"
    assert_field "Handle", with: ""
    find(".checkbox-field span", text: /I confirm this is the correct account/).click
    assert_checked_field "I confirm this is the correct account.", exact: false
  ensure
    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
  end

  test "PayPal.Me handles and member contact choices preserve each input when switching providers" do
    users(:alex).roles = [ roles(:platform_admin) ]
    log_in_as(users(:alex))
    [ edit_profile_payout_destination_path, edit_admin_user_payout_destination_path(users(:sam)) ].each_with_index do |path, index|
      visit path
      choose "Venmo"
      assert_text "Enter your Venmo handle—for example, @ahonnold."
      assert_field "payout_destination_identifier", placeholder: "ahonnold"
      fill_in "payout_destination_identifier", with: "@test-handle"
      unless index.zero?
        select "Email address", from: "Venmo recipient type"
        assert_no_text "Enter your Venmo handle"
        assert_no_selector ".payout-handle-prefix"
        assert_field "payout_destination_identifier", with: ""
        fill_in "payout_destination_identifier", with: "venmo@example.test"
        select "Handle", from: "Venmo recipient type"
        assert_field "payout_destination_identifier", with: "test-handle", placeholder: "ahonnold"
      end
      choose "PayPal"
      assert_field "Handle", placeholder: "ahonnold", with: ""
      if index.zero?
        select "Email address", from: "PayPal recipient type"
        assert_no_selector ".payout-handle-prefix"
        fill_in "payout_destination_identifier", with: "contact@example.test"
        select "Phone number", from: "PayPal recipient type"
        assert_field "payout_destination_identifier", with: ""
        select "Email address", from: "PayPal recipient type"
        assert_field "payout_destination_identifier", with: "contact@example.test"
        select "Handle", from: "PayPal recipient type"
      else
        assert_no_selector "select#payout_destination_paypal_recipient_type", visible: :all
      end
      assert_text "Enter your PayPal handle—for example, @ahonnold."
      assert_no_text "PayPal.Me" unless index.zero?
      assert_selector "label[for=payout_destination_identifier] .required-marker"
      [ 320, 760, 1440 ].each do |width|
        resize(width)
        assert page.evaluate_script("document.documentElement.scrollWidth <= innerWidth")
      end
      fill_in "Handle", with: "@Climber42"
      choose "Venmo"
      assert_field "payout_destination_identifier", with: "test-handle"
      choose "PayPal"
      assert_field "Handle", with: "Climber42"
      if index.zero?
        check "I confirm this is the correct account.", exact: false
        click_button "Confirm destination"
        assert_current_path reimbursements_path
      else
        click_button "Save reimbursement account"
        assert_current_path financial_activity_admin_user_path(users(:sam))
      end
      destination = users(index.zero? ? :alex : :sam).reload.payout_destination
      assert_equal [ "PAYPAL_ME", "Climber42" ], [ destination.recipient_type, destination.identifier ]
      visit path
      assert_field "Handle", with: "Climber42", placeholder: "ahonnold"
    end
  ensure
    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
  end

  test "both editors keep a fixed prefix outside pasted handles and enforce provider lengths" do
    users(:alex).roles = [ roles(:platform_admin) ]
    log_in_as(users(:alex))
    resize(320)
    [ edit_profile_payout_destination_path, edit_admin_user_payout_destination_path(users(:sam)) ].each_with_index do |path, index|
      visit path
      check "I confirm this is the correct account.", exact: false if index.zero?
      %w[Venmo PayPal].each do |wallet|
        choose wallet
        max = wallet == "PayPal" ? 20 : 63
        field = "payout_destination_identifier"
        [ 320, 1440 ].each do |width|
          resize(width)
          assert_selector ".payout-handle-prefix[aria-hidden=true]", exact_text: "@", count: 1
          assert_field field, placeholder: "ahonnold"
          fill_in field, with: ""
          assert_selector "##{field}:placeholder-shown"
          assert_prefix_alignment
          page.execute_script(<<~JS)
            const input = document.getElementById("payout_destination_identifier")
            input.value = "@ahonnold"
            input.dispatchEvent(new InputEvent("input", { bubbles: true, inputType: "insertFromPaste" }))
          JS
          assert_field field, with: "ahonnold"
          assert_equal "ahonnold", find_field(field).evaluate_script("new FormData(this.form).get(this.name)")
          assert_prefix_alignment
        end
        resize(320)
        [ "invalid!", "a" * (max + 1) ].each do |value|
          fill_in field, with: value
          assert_selector "##{field}:invalid"
          click_button(index.zero? ? "Confirm destination" : "Save reimbursement account")
          assert_selector "#payout-identifier-error", text: "Enter your #{wallet} handle—for example, @ahonnold."
          assert_selector "##{field}[aria-invalid=true]:focus"
          assert_field field, with: value
          assert page.evaluate_script("document.documentElement.scrollWidth <= innerWidth")
        end
        fill_in field, with: "a" * max
        assert_selector "##{field}:valid"
        assert_no_selector "#payout-identifier-error"
      end
    end
  ensure
    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
  end

  test "members save and reopen PayPal email and phone recipients" do
    user = users(:sam)
    log_in_as(user)
    [ [ "Email address", "sample@example.test", "sample@example.test" ], [ "Phone number", "(415) 555-0123", "+14155550123" ] ].each do |type, input, saved|
      visit edit_profile_payout_destination_path
      choose "PayPal"
      select type, from: "PayPal recipient type"
      if type == "Email address"
        fill_in "payout_destination_identifier", with: "alex@example"
        assert_selector "#payout_destination_identifier:invalid"
      end
      fill_in "payout_destination_identifier", with: input
      check "I confirm this is the correct account.", exact: false
      click_button "Confirm destination"
      assert_current_path reimbursements_path
      assert_equal saved, user.reload.payout_destination.identifier
      click_link "Edit reimbursement account"
      assert_select "PayPal recipient type", selected: type
      assert_field "payout_destination_identifier", with: saved
    end
  end

  test "a rejected Venmo handle shows an inline error and can be corrected" do
    users(:alex).roles = [ roles(:platform_admin) ]
    log_in_as(users(:alex))
    visit edit_profile_payout_destination_path
    choose "Venmo"
    assert_text "Enter your Venmo handle—for example, @ahonnold."
    fill_in "Venmo handle", with: "@cragmont!"
    find_field("I confirm this is the correct account.", exact: false).send_keys(:space)
    click_button "Confirm destination"

    assert_selector ".field #payout-identifier-error", text: /Enter your Venmo handle—for example, @ahonnold/
    assert_no_selector ".payout-destination-panel .form-errors"
    assert_field "Venmo handle", with: "cragmont!"
    assert_checked_field "Venmo"
    assert_checked_field "I confirm this is the correct account.", exact: false
    [ 360, 760, 1440 ].each do |width|
      resize(width)
      assert_operator page.evaluate_script("document.documentElement.scrollWidth - innerWidth"), :<=, 0
    end

    fill_in "Venmo handle", with: "@cragmont-test"
    click_button "Confirm destination"
    assert_current_path reimbursements_path
    destination = users(:alex).payout_destination
    assert_equal [ "USER_HANDLE", "cragmont-test" ], [ destination.recipient_type, destination.identifier ]
    click_link "Edit reimbursement account"
    assert_field "Venmo handle", with: "cragmont-test", placeholder: "ahonnold"
  ensure
    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
  end

  test "a participant editing a saved Venmo phone sees a blank handle and can switch wallets safely" do
    participant = users(:sam)
    destination = participant.create_payout_destination!(wallet: "venmo", venmo_recipient_type: "PHONE",
      identifier: "+14155550123", confirmed_at: Time.current)
    log_in_as(participant)
    visit edit_profile_payout_destination_path
    assert_checked_field "Venmo"
    assert_no_field "Venmo recipient type"
    assert_field "Venmo handle", with: "", placeholder: "ahonnold"
    assert_selector "label[for=payout_destination_identifier] .required-marker"
    assert_text "Your saved Venmo account is unchanged."
    assert_no_text "US mobile number"
    [ 320, 360, 760, 1440 ].each do |width|
      resize(width)
      assert page.evaluate_script("document.documentElement.scrollWidth <= innerWidth")
    end
    click_link "Cancel"
    assert_selector ".payout-destination-value", text: "Venmo: (415) 555-0123"
    assert_equal "PHONE", destination.reload.recipient_type
    click_link "Edit reimbursement account"
    choose "PayPal"
    assert_no_text "Your saved Venmo account is unchanged."
    fill_in "Handle", with: "@Replacement42"
    check "I confirm this is the correct account.", exact: false
    click_button "Confirm destination"
    assert_current_path reimbursements_path
    assert_equal [ "paypal", "PAYPAL_ME", "Replacement42" ], [ destination.reload.wallet, destination.recipient_type, destination.identifier ]
  ensure
    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
  end

  test "a saved legacy PayPal email can still be reviewed on narrow screens" do
    campsite = campsites(:yosemite_a)
    campsite.update!(registration_fee: "84.25")
    identifier = "#{'a' * 54}@#{'b' * 49}.example"
    users(:alex).roles = [ roles(:platform_admin) ]
    log_in_as(users(:alex))

    with_paypal_env do
      resize(360)
      users(:alex).create_payout_destination!(wallet: "paypal", identifier: identifier, confirmed_at: Time.current)
      visit reimbursements_path
      assert_selector "h2", exact_text: "Reimbursement Account"
      assert_link "Edit reimbursement account", href: edit_profile_payout_destination_path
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
      within "#campsite-reimbursement-#{campsite.id}" do
        assert_no_text identifier
        [ 360, 760, 1440 ].each do |width|
          resize(width)
          provider = find_button("Open PayPal", exact: true)
          review = find("a.button.secondary", text: "Review & Send Reimbursement")
          record = find("button.button.secondary", text: "Record manual reimbursement")
          assert_equal 54, provider.native.rect.height
          assert_equal 50, record.native.rect.height
          [ provider, record, review ].each do |action|
            assert_operator action.evaluate_script("this.scrollWidth"), :<=, action.evaluate_script("this.clientWidth")
            assert_in_delta provider.native.rect.width, action.native.rect.width, 1
          end
          assert_operator provider.native.rect.y + provider.native.rect.height, :<, record.native.rect.y
          assert_operator record.native.rect.y + record.native.rect.height, :<, review.native.rect.y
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

  def assert_prefix_alignment
    gap, offset, sizes_match = find_field("payout_destination_identifier").evaluate_script(<<~JS)
      (() => {
        const box = this.getBoundingClientRect()
        const style = getComputedStyle(this)
        const prefix = document.querySelector(".payout-handle-prefix")
        const rect = prefix.getBoundingClientRect()
        return [
          box.left + parseFloat(style.borderLeftWidth) + parseFloat(style.paddingLeft) - rect.right,
          (rect.top + rect.bottom - box.top - box.bottom) / 2,
          getComputedStyle(prefix).fontSize === style.fontSize
        ]
      })()
    JS
    assert_in_delta 0, gap, 0.5
    assert_in_delta 0, offset, 1
    assert sizes_match
  end

  def resize(width)
    page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: width, height: 900, deviceScaleFactor: 1, mobile: false)
  end
end

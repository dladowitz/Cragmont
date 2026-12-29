require "application_system_test_case"

class RequesterAccountsTest < ApplicationSystemTestCase
  setup do
    @member = users(:sam)
    @admin = assign_role(users(:alex), :finance_admin)
    @admin.create_payout_destination!(wallet: "venmo", identifier: "other-admin", confirmed_at: Time.current)
    log_in_as(@admin)
  end

  test "campsite payments use the registered wallet and saved site for standalone and linked rows" do
    site = campsites(:yosemite_a)
    site.update!(registered_by: @member, registration_fee: "84.25")
    wallet = @member.create_payout_destination!(wallet: "venmo", identifier: "test-wallet", confirmed_at: Time.current)
    note = "Cragmont Climbing: Upper Pines campsite A12 / June 12th - June 15th, 2026"
    campsites(:yosemite_b).update!(registration_fee: "20")
    wallet_sizes = {}
    %w[Venmo PayPal].each do |provider|
      if provider == "PayPal"
        wallet.update!(wallet: "paypal", paypal_recipient_type: "PAYPAL_ME", identifier: "TestWallet")
        site.campground.update!(recreation_gov: false)
        @member.reimbursement_requests.create!(campground: site.campground, campsite: site, campsite_number: site.site_number,
          arrival_date: site.arrival_date, checkout_date: site.checkout_date, fees_paid: "84.25",
          field_confirmations: ReimbursementRequest::REVIEW_FIELDS.index_with { @admin.id })
      end
      bare_recipient = wallet.identifier
      wallet.update_column(:identifier, "@#{bare_recipient}")
      visit admin_campsite_reimbursements_path
      intercept_venmo
      assert_no_text :all, bare_recipient
      assert_selector "#campsite-reimbursement-#{site.id} td[data-label=Status] .status.danger-status", text: /Not reimbursed/i
      within "#campsite-reimbursement-#{site.id} td[data-label=Actions] .finance-payment" do
        assert_no_selector ".requester-account, .requester-amount, .requester-note, .reimbursement-copy-icon"
        guidance = "This opens a #{provider} payment link with pre-filled recipient and amount.\n\n" \
          "This won’t automatically pay. Confirm details on #{provider} before pressing pay.\n\nMake sure you are already logged into #{provider}."
        [ 1440, 981, 760, 360, 320 ].each do |width|
          page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: width, height: 940, deviceScaleFactor: 1, mobile: width <= 760)
          assert_wallet_guidance(provider, guidance, width, nil, height: 54)
          record = find_button("Record manual reimbursement")
          open = find_button("Open #{provider} and pay")
          dimensions = open.evaluate_script(<<~JS)
            (() => {
              const style = getComputedStyle(this)
              return [style.width, style.height, style.padding, style.fontSize, style.fontWeight, style.lineHeight]
            })()
          JS
          wallet_sizes[width] = dimensions if provider == "Venmo"
          assert_equal wallet_sizes.fetch(width), dimensions
          assert_in_delta 50, record.native.rect.height, 2
          assert_in_delta record.native.rect.width, open.native.rect.width, 1
          assert_operator open.native.rect.y + open.native.rect.height, :<, record.native.rect.y
          assert page.evaluate_script("document.documentElement.scrollWidth <= innerWidth")
          assert open.evaluate_script("this.closest('.table-wrapper').scrollWidth <= this.closest('.table-wrapper').clientWidth")
        end
        page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: 1100, height: 520, deviceScaleFactor: 1, mobile: false)
        open = find_button("Open #{provider} and pay")
        page.scroll_to(open, align: :top)
        open.hover
        tip = find("[role=tooltip]")
        assert_equal guidance, tip.evaluate_script("this.innerText")
        assert tip.evaluate_script("this.getBoundingClientRect().top >= 0 && this.getBoundingClientRect().bottom <= innerHeight")
        assert_empty page.evaluate_script("window.providerOpens")
        click_button "Open #{provider} and pay"
        if provider == "Venmo"
          assert_no_selector "button[aria-busy=true]"
          assert_no_text "If Venmo didn’t open"
          assert_venmo_open(bare_recipient, "84.25", note)
        else
          assert_text "If PayPal didn’t open"
          assert_equal [ [ "https://www.paypal.com/paypalme/TestWallet/84.25USD", "_blank", "noopener,noreferrer" ] ],
            page.evaluate_script("window.providerOpens.splice(0)")
        end
        site.touch
        click_button "Open #{provider} and pay"
        assert_text "Refresh this page"
        assert_empty page.evaluate_script("window.providerOpens")
        assert_nil site.reload.reimbursement_attempt
      end
    end
  ensure
    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
  end

  test "Finance details open Venmo for only the selected request after a click with keyboard and touch guidance" do
    destination = @member.create_payout_destination!(wallet: "venmo", identifier: "test-climber", confirmed_at: Time.current)
    @admin.roles = [ roles(:finance_admin) ]
    request = @member.reimbursement_requests.create!(campground: campgrounds(:hidden_valley), campsite_number: "#204",
      arrival_date: "2026-07-01", checkout_date: "2026-07-03", fees_paid: "127.40",
      field_confirmations: ReimbursementRequest::REVIEW_FIELDS.index_with { @admin.id })
    expense = @member.reimbursement_requests.create!(request_type: "club_expense", expense_date: "2026-07-01",
      description: "Team supplies", fees_paid: "1234.05")
    visit admin_reimbursement_requests_path
    assert_no_text :all, destination.identifier
    assert_no_button "Open Venmo and pay"
    within("#reimbursement_request_#{request.id}") { click_link "View details to pay or record reimbursement" }
    assert_selector ".finance-payment > dl .requester-provider dt", exact_text: "Provider"
    assert_selector ".requester-provider .requester-wallet", exact_text: "Venmo"
    assert_selector ".requester-provider + .requester-account dt", exact_text: "Handle"
    assert_no_text "Reimbursement account"
    assert_no_text "Venmo · Handle"
    assert_no_text "Current reimbursement account"
    assert_no_text "No money will be sent."
    intercept_venmo
    stub_clipboard
    note = "Cragmont Climbing: Hidden Valley campsite 204 / July 1st - July 3rd, 2026"
    reminder = "This won’t automatically pay. Confirm details on Venmo before pressing pay.\n\nMake sure you are already logged into Venmo."
    guidance = "This opens a Venmo payment link with pre-filled recipient and amount.\n\n#{reminder}"
    assert_no_text :all, "Verify the recipient and amount in Venmo before paying."
    [ 1440, 981, 760, 360, 320 ].each do |width|
      page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: width, height: 940, deviceScaleFactor: 1, mobile: width <= 760)
      assert_selector ".finance-reservation > section:first-child dd", exact_text: "$127.40", count: 1
      assert_selector ".finance-payment > dl .requester-amount dd", exact_text: "$127.40", count: 1
      within ".finance-payment > dl" do
        row = find(".requester-amount + .requester-description")
        row.assert_selector "dt", exact_text: "Description"
        value = row.find("[data-reimbursement-copy-target=description]", exact_text: note)
        copy = row.find("button[aria-label='Copy description']")
        assert_equal "Copy description", copy.native.accessible_name
        assert_operator copy.native.rect.width, :>=, 44 if width <= 980
        assert_operator copy.native.rect.x, :>=, value.native.rect.x + value.native.rect.width - 1
        assert value.evaluate_script("this.scrollWidth <= this.clientWidth + 1 && this.scrollHeight <= this.clientHeight + 1")
        assert_operator value.native.rect.height, :>, 24 if width <= 360
        assert_wallet_guidance("Venmo", guidance, width, copy)
      end
      assert_no_text :all, "Record the payment here afterward"
      provider = find(".finance-payment > dl .venmo-payment-action")
      record = find_button("Record manual reimbursement")
      assert_in_delta 72, provider.find("button").native.rect.height, 1
      assert_in_delta 66, record.native.rect.height, 1
      [ provider.find("button"), record ].each do |button|
        assert button.evaluate_script(<<~JS), "Uncentered action at #{width}px"
          (() => {
            const range = document.createRange()
            range.selectNodeContents(this)
            const text = range.getBoundingClientRect()
            const bounds = this.getBoundingClientRect()
            return Math.abs(text.top + text.bottom - bounds.top - bounds.bottom) < 4 &&
              Math.abs(text.left + text.right - bounds.left - bounds.right) < 4
          })()
        JS
      end
      assert record.evaluate_script("this.scrollWidth <= this.clientWidth && this.scrollHeight <= this.clientHeight")
      assert_in_delta 16, record.native.rect.y - (provider.native.rect.y + provider.native.rect.height), 2
      assert page.evaluate_script("document.documentElement.scrollWidth <= innerWidth")
    end
    assert_empty page.evaluate_script("window.providerOpens")
    within ".finance-payment > dl" do
      assert_empty copied
      find("button[aria-label='Copy description']").send_keys(:enter)
      assert_selector "[role=status]", exact_text: "Description copied."
      assert_equal [ note ], copied
      find_button("Open Venmo and pay").send_keys(:enter)
      assert_selector "[role=status]", exact_text: "If Venmo didn’t open, allow pop-ups or copy the recipient, amount, and description."
      assert_venmo_open(destination.identifier, "127.40", copied.sole)
      page.execute_script("window.rejectCopy = true")
      find("button[aria-label='Copy description']").click
      assert_selector "[role=status]", exact_text: "Copy failed. Select the description and copy it manually."
      assert_equal note, page.evaluate_script("window.getSelection().toString()")
    end
    click_link "Back to requests"
    within("#reimbursement_request_#{expense.id}") { click_link "View details to pay or record reimbursement" }
    assert_selector "h2", exact_text: "View expense details"
    intercept_venmo
    within ".finance-payment > dl" do
      assert_selector "[role=tooltip]"
      assert_no_text "Verify the recipient and amount in Venmo before paying."
      click_button "Open Venmo and pay"
      assert_selector "[role=status]", exact_text: "If Venmo didn’t open, allow pop-ups or copy the recipient, amount, and description."
      assert_no_selector ".requester-note"
      assert_venmo_open(destination.identifier, "1234.05", "Cragmont Climbing: Team supplies")
      expense.withdrawn!
      click_button "Open Venmo and pay"
      assert_text "Venmo is unavailable for this request"
      assert_empty page.evaluate_script("window.providerOpens")
    end
    destination.update!(venmo_recipient_type: "EMAIL", identifier: "legacy@example.test")
    visit edit_admin_reimbursement_request_path(request)
    intercept_venmo
    assert_selector "[role=tooltip]", exact_text: reminder
    assert_no_text "pre-filled"
    click_button "Open Venmo and pay"
    assert_selector "[role=status]", exact_text: "If Venmo didn’t open, allow pop-ups or copy the recipient, amount, and description."
    assert_no_selector ".requester-note"
    assert_equal [ [ "https://account.venmo.com/pay", "_blank", "noopener,noreferrer" ] ], page.evaluate_script("window.providerOpens")
    assert request.reload.pending?
    assert_nil request.campsite
    assert_nil request.campsite_reimbursement
    assert_nil expense.reload.campsite_reimbursement
  ensure
    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
  end

  test "PayPal shortcuts copy only the requested values on details and the manual dialog" do
    destination = @member.create_payout_destination!(wallet: "paypal", identifier: "a-long-test-recipient-for-a-club-dinner@example.test", confirmed_at: Time.current)
    expense = @member.reimbursement_requests.create!(request_type: "club_expense", expense_date: "2026-06-30",
      description: "Club dinner", paid_to: "Summit Market", fees_paid: "1234.50")
    visit edit_admin_reimbursement_request_path(expense)
    stub_clipboard
    assert_text "Summit Market"
    assert_no_text "other-admin"
    assert_layout(".admin-expense-details")
    assert_empty copied
    assert_no_difference "CampsiteReimbursementAttempt.count" do
      within ".finance-payment > dl" do
        assert_link "Open PayPal", href: "https://www.paypal.com/"
        find("button[aria-label='Copy recipient']").send_keys(:enter)
        assert_selector "[role=status]", text: "Recipient copied."
        assert_equal [ destination.identifier ], copied
        find("button[aria-label='Copy amount']").click
        assert_selector "[role=status]", text: "Amount copied."
        assert_equal [ destination.identifier, "1234.50" ], copied
        find("button[aria-label='Copy description']").click
        assert_selector "[role=status]", text: "Description copied."
        assert_equal [ destination.identifier, "1234.50", "Cragmont Climbing: #{expense.description}" ], copied
      end
      click_button "Record manual reimbursement"
      assert_layout("dialog[open]")
      within "dialog[open]" do
        assert_link "Open PayPal", href: "https://www.paypal.com/"
        assert_no_text "other-admin"
        assert_no_text "Amount copied."
        assert_no_button "Copy amount"
        assert_select "Reimbursement method", selected: "PayPal"
        assert_selector ".requester-amount dd", exact_text: "$1234.50"
        page.execute_script("window.rejectCopy = true")
        find("button[aria-label='Copy recipient']").send_keys(:enter)
        assert_selector "[role=status]", text: /Copy failed.*copy it manually/
        assert_equal destination.identifier, page.evaluate_script("window.getSelection().toString()")
        assert_equal 3, copied.length
        click_button "Cancel"
      end
    end
    assert expense.reload.pending?
    assert_nil expense.campsite_reimbursement
  ensure
    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
  end

  test "campsite account, Venmo and copy controls stay on Finance details outside the recording dialog" do
    destination = @member.create_payout_destination!(wallet: "venmo", identifier: "private-test-climber", confirmed_at: Time.current)
    campground = campgrounds(:hidden_valley)
    campground.update!(name: "Pine & Cedar's #2 + East? 50%")
    record = @member.reimbursement_requests.create!(campground: campground, campsite_number: "Campsite #72",
      arrival_date: "2026-07-01", checkout_date: "2026-07-03", fees_paid: "7.05",
      field_confirmations: ReimbursementRequest::REVIEW_FIELDS.index_with { @admin.id })
    note = "Cragmont Climbing: Pine & Cedar's #2 + East? 50% campsite 72 / July 1st - July 3rd, 2026"
    visit admin_reimbursement_requests_path
    assert_no_text :all, destination.identifier
    assert_no_selector ".reimbursement-shortcuts", visible: :all
    click_link "View details to pay or record reimbursement"
    assert_selector "h2", exact_text: "View Campsite Details"
    stub_clipboard
    intercept_venmo
    click_button "Record manual reimbursement"
    within "dialog[open]" do
      assert_no_text :all, destination.identifier
      assert_no_venmo_launch
      assert_empty copied
      assert_select "Reimbursement method", selected: "Venmo"
      assert_no_selector ".reimbursement-copy-icon", visible: :all
      assert_selector ".requester-amount dd", exact_text: "$7.05"
      click_button "Cancel"
    end
    assert_no_selector "dialog[open]"
    assert_no_selector ".confirmation-row"
    assert_text destination.identifier
    intercept_venmo
    find("button[aria-label='Copy description']").click
    assert_text "Description copied."
    assert_equal note, copied.last
    assert_venmo_prefill(destination.identifier, "7.05", copied.last)
    @admin.roles = [ roles(:platform_admin) ]
    visit edit_admin_campsite_review_path(record)
    assert_selector "h2", exact_text: "Confirm Campsite Details"
    assert_checked_field "confirm_user"
    assert_selector ".confirmation-row strong", exact_text: "Requested by"
    assert_selector ".confirmation-row span", exact_text: @member.full_name
    assert_no_selector ".confirmation-row .requester-account", visible: :all
    assert_no_text destination.identifier
    assert_no_text "Current reimbursement account"
    assert_no_button "Open Venmo and pay"
    uncheck "confirm_user"
    assert_text "6 of 7 checked"
    fill_in "Fees paid", with: "9"
    assert_no_button "Open Venmo and pay"
    assert_no_button "Copy recipient"
    assert_no_button "Record manual reimbursement", disabled: :all
    assert record.reload.pending?
    assert_nil record.campsite_reimbursement
  ensure
    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
  end

  test "the exact Venmo note is available on details and the recording dialog shows the campsite first" do
    @member.create_payout_destination!(wallet: "venmo", identifier: "test-camper", confirmed_at: Time.current)
    campground = campgrounds(:upper_pines)
    campground.update!(recreation_gov: false)
    record = @member.reimbursement_requests.create!(campground: campground, campsite_number: "#204",
      arrival_date: "2026-07-01", checkout_date: "2026-07-03", fees_paid: "127.40",
      field_confirmations: ReimbursementRequest::REVIEW_FIELDS.index_with { @admin.id })
    note = "Cragmont Climbing: Upper Pines campsite 204 / July 1st - July 3rd, 2026"
    visit edit_admin_reimbursement_request_path(record)
    intercept_venmo
    assert_venmo_prefill("test-camper", "127.40", note, keyboard: true)
    click_button "Record manual reimbursement"
    assert_layout("dialog[open]")
    within "dialog[open]" do
      assert_no_selector ".requester-account, .requester-provider, .reimbursement-copy-icon", visible: :all
      assert_no_text :all, "test-camper"
      assert_select "Reimbursement method", selected: "Venmo"
      assert_no_venmo_launch
      assert_selector ".manual-reimbursement-summary > div:nth-child(2) dd", text: "Upper Pines · Campsite #204"
      assert_button "Record Reimbursement"
      click_button "Cancel"
    end
    assert record.reload.pending?
    assert_nil record.campsite_reimbursement
  ensure
    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
  end

  test "campsite Venmo notes use calendar ordinals, include crossing years and follow an assigned site" do
    @member.create_payout_destination!(wallet: "venmo", identifier: "test-camper", confirmed_at: Time.current)
    record = @member.reimbursement_requests.create!(campground: campgrounds(:hidden_valley),
      arrival_date: "2026-06-11", checkout_date: "2026-06-13", fees_paid: "4.01",
      field_confirmations: ReimbursementRequest::REVIEW_FIELDS.index_with { @admin.id })
    [
      [ "2026-06-11", "2026-06-13", "June 11th - June 13th, 2026" ],
      [ "2026-08-31", "2026-09-02", "August 31st - September 2nd, 2026" ],
      [ "2026-12-23", "2027-01-12", "December 23rd, 2026 - January 12th, 2027" ]
    ].each do |arrival, checkout, range|
      record.update!(arrival_date: arrival, checkout_date: checkout)
      visit edit_admin_reimbursement_request_path(record)
      intercept_venmo
      assert_venmo_prefill("test-camper", "4.01", "Cragmont Climbing: Hidden Valley / #{range}")
    end

    record.update!(arrival_date: "2026-12-04", checkout_date: "2026-12-07")
    site = record.build_trip_campsite
    site.assign_attributes(trip: trips(:jtree), site_number: "Campsite #H-9", participant_capacity: 6, car_capacity: 2)
    assert record.add_campsite_to_trip(site, created_by: @admin)
    assert_nil record.reload.campsite_number
    visit edit_admin_reimbursement_request_path(record)
    intercept_venmo
    note = "Cragmont Climbing: Hidden Valley campsite H-9 / December 4th - December 7th, 2026"
    assert_venmo_prefill("test-camper", "4.01", note)
    click_button "Record manual reimbursement"
    within "dialog[open]" do
      assert_no_venmo_launch
      assert_text "Hidden Valley · Campsite #H-9"
      click_button "Cancel"
    end
    assert record.reload.pending?
    assert_nil site.reload.campsite_reimbursement
  end

  test "Venmo prefills the same club expense description as the copy button" do
    destination = @member.create_payout_destination!(wallet: "venmo", identifier: "test-climber", confirmed_at: Time.current)
    destination.update_column(:identifier, "@test-climber")
    expense = @member.reimbursement_requests.create!(request_type: "club_expense", expense_date: "2026-12-31",
      paid_to: "Example vendor", description: "Cragmont Climbing: Firewood & ice + supplies for trip #2", fees_paid: "1234.50")
    visit edit_admin_reimbursement_request_path(expense)
    intercept_venmo
    stub_clipboard
    assert_no_difference "CampsiteReimbursementAttempt.count" do
      assert_layout(".admin-expense-details")
      find("button[aria-label='Copy description']").click
      assert_text "Description copied."
      assert_equal [ expense.description ], copied
      assert_venmo_prefill("test-climber", "1234.50", copied.sole, keyboard: true)
      click_button "Record manual reimbursement"
      assert_layout("dialog[open]")
      within "dialog[open]" do
        assert_no_venmo_launch
        assert_text "Example vendor · #{expense.description}"
        assert_select "Reimbursement method", selected: "Venmo"
        stub_clipboard
        find("button[aria-label='Copy recipient']").send_keys(:enter)
        assert_text "Recipient copied."
        assert_equal [ "test-climber" ], copied
        click_button "Cancel"
      end
    end
    assert expense.reload.pending?
    assert_nil expense.campsite_reimbursement
  ensure
    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
  end

  test "Venmo sends the displayed cancellation fee and stay details as the note" do
    @member.create_payout_destination!(wallet: "venmo", identifier: "JulesEichorn", confirmed_at: Time.current)
    site = campsites(:yosemite_a)
    site.update!(registered_by: @member)
    cancellation = site.create_campsite_cancellation!(holder: @member, requested_by: @admin,
      reimbursed_cents: 0, estimated_cents: 0, confirmed_at: Time.current)
    fee = @member.reimbursement_requests.create!(request_type: :club_expense, campsite_cancellation: cancellation,
      description: "Campsite cancellation fee · #{cancellation.fee_label}", expense_date: PacificTime.date(cancellation.confirmed_at), fees_paid: "10.00")
    visit edit_admin_reimbursement_request_path(fee)
    intercept_venmo
    note = "Cragmont Climbing: Campsite cancellation fee – Upper Pines campsite A12 / June 12th - June 15th, 2026"
    assert_venmo_prefill("JulesEichorn", "10.00", note)
    assert fee.reload.pending?
    assert_nil fee.campsite_reimbursement
  end

  test "PayPal.Me opens a verified USD amount only on click and the note is copied separately" do
    destination = @member.create_payout_destination!(wallet: "paypal", paypal_recipient_type: "PAYPAL_ME", identifier: "SampleClimber42", confirmed_at: Time.current)
    destination.update_column(:identifier, "@SampleClimber42")
    campsite = @member.reimbursement_requests.create!(campground: campgrounds(:hidden_valley), campsite_number: "72",
      arrival_date: "2026-07-01", checkout_date: "2026-07-03", fees_paid: "7.05",
      field_confirmations: ReimbursementRequest::REVIEW_FIELDS.index_with { @admin.id })
    expense = @member.reimbursement_requests.create!(request_type: "club_expense", expense_date: "2026-07-01",
      description: "Private details", fees_paid: "1234.50")
    [ [ campsite, "7.05", "Cragmont Climbing: Hidden Valley campsite 72 / July 1st - July 3rd, 2026" ],
      [ expense, "1234.50", "Cragmont Climbing: #{expense.description}" ] ].each do |record, amount, note|
      field = "description"
      visit edit_admin_reimbursement_request_path(record)
      stub_clipboard
      page.execute_script("window.providerOpens = []; window.open = (...args) => window.providerOpens.push(args)")
      assert_no_selector "a[href*='paypal.com']", visible: :all
      [ 1440, 360, 320 ].each do |width|
        page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: width, height: 900, deviceScaleFactor: 1, mobile: width <= 760)
        assert page.evaluate_script("document.documentElement.scrollWidth <= innerWidth")
        assert_selector ".requester-#{field} [data-reimbursement-copy-target=#{field}]", exact_text: note
        guidance = "This opens a PayPal payment link with pre-filled recipient and amount.\n\n" \
          "This won’t automatically pay. Confirm details on PayPal before pressing pay.\n\nMake sure you are already logged into PayPal."
        within ".finance-payment > dl" do
          assert_wallet_guidance("PayPal", guidance, width, find("button[aria-label='Copy #{field}']"))
        end
      end
      within ".finance-payment > dl" do
        assert_no_text "Copy the note and paste"
        %W[recipient amount #{field}].each { |key| find("button[aria-label='Copy #{key}']").click }
        assert_equal [ "SampleClimber42", amount, note ], copied
        assert_empty page.evaluate_script("window.providerOpens")
        find_button("Open PayPal and pay").send_keys(:enter)
        assert_selector "[role=status]", exact_text: "If PayPal didn’t open, allow pop-ups or copy the recipient and amount."
        assert_equal [ [ "https://www.paypal.com/paypalme/SampleClimber42/#{amount}USD", "_blank", "noopener,noreferrer" ] ],
          page.evaluate_script("window.providerOpens.splice(0)")
      end
      click_button "Record manual reimbursement"
      within "dialog[open]" do
        assert_select "Reimbursement method", selected: "PayPal"
        assert_no_button "Open PayPal"
        click_button "Cancel"
      end
      assert record.reload.pending?
      assert_nil record.campsite_reimbursement
      record.withdrawn!
      click_button "Open PayPal and pay"
      assert_text "PayPal is unavailable"
      assert_empty page.evaluate_script("window.providerOpens")
    end
  ensure
    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
  end

  private

  def assert_wallet_guidance(provider, guidance, width, copy, height: 72)
    button = find_button("Open #{provider} and pay", exact: true)
    assert button.evaluate_script("this.scrollWidth <= this.clientWidth && this.scrollHeight <= this.clientHeight")
    assert_operator button.native.rect.height, :>=, 44 if width <= 980
    page.scroll_to(button, align: :center)
    if width > 980
      button.hover
      assert_selector "[role=tooltip]"
      if copy
        copy.hover
        copy.send_keys(:tab)
      else
        button.send_keys(:tab)
        page.send_keys([ :shift, :tab ])
      end
      assert_selector ".wallet-payment-action button:focus"
    end
    tooltip = find("[role=tooltip]")
    assert_equal guidance, tooltip.evaluate_script("this.innerText")
    assert_equal tooltip[:id], button["aria-describedby"]
    assert tooltip.evaluate_script(<<~JS), "Clipped or missing #{provider} line break at #{width}px"
      (() => {
        const box = this.getBoundingClientRect()
        const lineHeight = parseFloat(getComputedStyle(this).lineHeight)
        const paragraphs = [...this.querySelectorAll("span")].map(line => line.getBoundingClientRect())
        return box.right <= innerWidth && box.left >= 0 && box.top >= 0 && box.bottom <= innerHeight &&
          this.scrollWidth <= this.clientWidth && this.scrollHeight <= this.clientHeight &&
          paragraphs.length === 3 && paragraphs.at(-1).bottom <= box.bottom &&
          paragraphs.slice(1).every((paragraph, index) => {
            const gap = paragraph.top - paragraphs[index].bottom
            return gap >= lineHeight - 1 && gap < lineHeight * 2
          })
      })()
    JS
    assert_in_delta height, button.native.rect.height, 1
  end

  # Intercept both script and native navigation so no payment site is contacted.
  def intercept_venmo
    page.execute_script(<<~JS)
      window.providerOpens = []
      window.open = (...args) => { window.providerOpens.push(args) }
      document.addEventListener("click", event => {
        if (event.target.closest('a[href^="https://account.venmo.com/"]')) event.preventDefault()
      })
    JS
  end

  def assert_no_venmo_launch
    assert_no_button "Open Venmo and pay", disabled: :all
    assert_no_selector ".venmo-payment-action, [role=tooltip], .requester-note", visible: :all
    assert_no_text :all, "logged into Venmo"
    assert_empty page.evaluate_script("window.providerOpens")
  end

  def assert_venmo_prefill(handle, amount, note, keyboard: false)
    link = find_button("Open Venmo and pay")
    assert_no_text :all, "Venmo note"
    assert_selector "[data-reimbursement-copy-target=description]", exact_text: note
    assert_selector "button[aria-label='Copy description']"
    link.hover
    assert_empty page.evaluate_script("window.providerOpens")
    keyboard ? link.send_keys(:enter) : link.click
    assert_text "If Venmo didn’t open"
    assert_venmo_open(handle, amount, note)
  end

  def assert_venmo_open(handle, amount, note)
    calls = page.evaluate_script("window.providerOpens.splice(0)")
    assert_equal 1, calls.size
    url, target, features = calls.first
    assert_equal "_blank", target
    assert_equal "noopener,noreferrer", features
    uri = URI.parse(url)
    assert_equal "https://account.venmo.com/pay", url.split("?").first
    assert_nil uri.fragment
    expected_note = URI.encode_www_form_component(note).gsub("+", "%20")
    assert_equal "recipients=#{handle}&amount=#{amount}&note=#{expected_note}", uri.query
    assert_equal [ [ "recipients", handle ], [ "amount", amount ], [ "note", note ] ], URI.decode_www_form(uri.query)
  end

  def stub_clipboard
    page.execute_script(<<~JS)
      window.copied = []
      Object.defineProperty(navigator, "clipboard", { configurable: true, value: {
        writeText: async text => {
          if (window.rejectCopy) throw new Error("Clipboard unavailable")
          window.copied.push(text)
        }
      } })
    JS
  end

  def copied
    page.evaluate_script("window.copied")
  end

  def assert_layout(scope)
    [ 1440, 820, 760, 360, 320 ].each do |width|
      page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: width, height: 900, deviceScaleFactor: 1, mobile: width <= 760)
      assert page.evaluate_script("document.documentElement.scrollWidth <= innerWidth")
      manual = scope == "dialog[open]"
      account = find("#{scope} #{manual ? '.manual-reimbursement-summary' : '.finance-payment > dl'}")
      page.scroll_to(account, align: :center)
      assert account.evaluate_script("this.scrollWidth <= this.clientWidth"), "Account overflow at #{width}px"
      if manual
        account.assert_no_selector "[aria-label='Copy amount'], [data-reimbursement-copy-target=amount]", visible: :all
        if account.has_selector?("dt", exact_text: "Campsite", wait: 0)
          rows = account.all(:xpath, "./div", count: 5)
          assert_equal [ "Requested by", "Campsite", "Dates", "Amount", "Recorded by" ], rows.map { |row| row.find("dt").text }
          assert_equal "Upper Pines · Campsite #204", rows[1].find("dd").text
          assert_equal "Jul 1, 2026 – Jul 3, 2026", rows[2].find("dd").text.squish
          assert_operator rows[1].native.rect.y, :<, rows[2].native.rect.y
          assert rows.all? { |row| row.evaluate_script("this.scrollWidth <= this.clientWidth") }
          account.assert_no_selector ".requester-account, .reimbursement-copy-icon", visible: :all
          next
        end
        term = account.find(".requester-account dt.visually-hidden", visible: :all)
        assert term.evaluate_script("getComputedStyle(this).clipPath === 'inset(50%)' && this.offsetWidth === 1")
        assert_in_delta account.find(".requester-amount dd:first-of-type").native.rect.x, account.find(".requester-account dd").native.rect.x, 1
      else
        wallet = account.find(".requester-wallet", exact_text: /^(Venmo|PayPal)$/)
        account.assert_selector ".requester-provider dt", exact_text: "Provider"
        account.assert_selector ".requester-account dt", exact_text: wallet.text == "Venmo" ? "Handle" : "Email"
        values = [ wallet, account.find(".payout-destination-value"), account.find("[data-reimbursement-copy-target=amount]") ]
        values.each do |value|
          assert_equal [ "400", "16px", "24px" ], value.evaluate_script(<<~JS)
            (() => {
              const style = getComputedStyle(this)
              return [style.fontWeight, style.fontSize, style.lineHeight]
            })()
          JS
        end
        assert account.evaluate_script(<<~JS), "Uneven provider, recipient and amount spacing at #{width}px"
          (() => {
            const [provider, recipient, amount] = [".requester-provider", ".requester-account", ".requester-amount"].map(
              selector => this.querySelector(selector + " dd").getBoundingClientRect()
            )
            return Math.abs(provider.bottom - recipient.top) <= 1 && Math.abs(recipient.bottom - amount.top) <= 1 &&
              Math.abs(provider.height - amount.height) <= 1 && recipient.height >= provider.height - 1
          })()
        JS
      end
      account.assert_no_text "Copy recipient"
      account.assert_no_text "Copy amount"
      (manual ? %w[recipient] : %w[recipient amount description]).each do |value|
        field = account.find("[data-reimbursement-copy-target=#{value}]")
        icon = account.find("button[aria-label='Copy #{value}']")
        assert_equal "Copy #{value}", icon.native.accessible_name
        assert_operator icon.native.rect.x, :>=, field.native.rect.x + field.native.rect.width - 1
        assert_in_delta icon.native.rect.y + icon.native.rect.height / 2, field.native.rect.y + field.native.rect.height / 2, 2
        assert_operator icon.native.rect.width, :>=, 44 if width <= 760
      end
      buttons = manual ? 1 : 4
      buttons += 1 if manual && account.has_link?("Open PayPal", wait: 0)
      account.all(".button", count: buttons).each do |control|
        assert control.evaluate_script("this.scrollWidth <= this.clientWidth && this.getBoundingClientRect().right <= innerWidth + 1")
        assert_operator control.native.rect.height, :>=, 44 if width <= 760
      end
    end
  end
end

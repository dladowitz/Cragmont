require "application_system_test_case"

class ManualReimbursementsTest < ApplicationSystemTestCase
  PAYABLE_LABEL = "View details to pay or record reimbursement"

  setup do
    @admin = assign_role(users(:alex), :finance_admin)
    @admin_label = "#{@admin.full_name} (Finance Admin, Site Admin)"
    @member = users(:sam)
    log_in_as(@admin)
  end

  test "campsite list records the linked request with an override and preserves inputs on error" do
    site = campsites(:yosemite_a)
    site.update!(registered_by: @member, registration_fee: "84.25")
    payer = User.create!(first_name: "Casey", last_name: "Climber", password: "password", roles: [ roles(:trip_admin) ])
    @member.create_payout_destination!(wallet: "venmo", identifier: "test-wallet", confirmed_at: Time.current)
    request = @member.reimbursement_requests.create!(campground: campgrounds(:hidden_valley), campsite: site,
      arrival_date: site.arrival_date, checkout_date: site.checkout_date, fees_paid: "84.25",
      field_confirmations: ReimbursementRequest::REVIEW_FIELDS.index_with { @admin.id })
    path = admin_campsite_reimbursements_path(filters: "1", reimbursement_status: [ "all" ])
    visit path
    trigger = find("#campsite-reimbursement-#{site.id} .record-external-reimbursement-button")
    [ 1440, 760, 360, 320 ].each do |width|
      page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: width, height: 900, deviceScaleFactor: 1, mobile: width <= 760)
      trigger.send_keys(:enter)
      within "dialog[open]" do
        assert_selector "h2:focus", exact_text: "Record manual reimbursement"
        assert_equal [ "Requested by", "Campsite", "Dates", "Amount", "Recorded by" ], all("dt").map(&:text)
        assert_text @member.full_name
        assert_text "Upper Pines · Campsite #A12"
        assert_equal [ site.arrival_date, site.checkout_date ].map(&:iso8601), all("time").map { |node| node[:datetime] }
        assert_text "$84.25"
        assert_text "#{@admin.full_name} (you)"
        assert_select "Reimbursement method", selected: "Venmo"
        assert_optional_placeholders
        assert_no_selector ".requester-account, .reimbursement-copy-icon, .wallet-payment-action"
        assert find(".signup-modal-content").evaluate_script("this.scrollWidth <= this.clientWidth")
        page.send_keys(:escape)
      end
      assert_no_selector "dialog[open]"
      assert trigger.evaluate_script("this === document.activeElement")
    end
    assert request.reload.pending?
    trigger.click
    within "dialog[open]" do
      select "Casey Climber (Trip Admin)", from: "Reimbursed by"
      assert_selector ".reimbursement-sender-label", text: "Casey Climber (Trip Admin)"
      select "Other", from: "Reimbursement method"
      fill_in "Confirmation number", with: "ABC-123"
      fill_in "Notes", with: "Club transfer"
      fill_in "Date of reimbursement", with: 2.days.from_now.to_date
      find_field("Date of reimbursement").send_keys(:escape, :tab)
      click_button "Record Reimbursement"
    end
    assert_selector "dialog[open] [role=alert]", text: "Enter a date on or before today."
    within "dialog[open]" do
      assert_select "Reimbursed by", selected: "Casey Climber (Trip Admin)"
      assert_select "Reimbursement method", selected: "Other"
      assert_field "Notes", with: "Club transfer"
      assert_field "Confirmation number", with: "ABC-123"
      fill_in "Date of reimbursement", with: Date.yesterday
      find_field("Date of reimbursement").send_keys(:escape, :tab)
      click_button "Record Reimbursement"
    end
    assert_text "Campsite reimbursement was recorded."
    assert_current_path path
    assert request.reload.paid?
    attempt = site.reload.reimbursement_attempt
    assert_equal [ @member, payer, @admin, "other", 8425 ], [ attempt.recipient, attempt.manual_sender, attempt.initiated_by, attempt.method, attempt.amount_cents ]
  ensure
    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
  end

  test "finance can cancel, correct and record an outside payment from a read-only club expense" do
    request = @member.reimbursement_requests.create!(request_type: "club_expense", expense_date: "2026-06-30",
      description: "Club dinner", paid_to: "Summit Market", fees_paid: "35.40")
    visit edit_admin_reimbursement_request_path(request)
    assert_button "Deny Reimbursement"
    assert_no_button "Save"
    find_button("Record manual reimbursement").send_keys(:enter)
    within "dialog[open]" do
      assert_selector "h2:focus", text: "Record manual reimbursement"
      assert_text "No money will be sent."
      assert_text "Summit Market · Club dinner"
      assert_text "$35.40"
      assert_text @admin.full_name
      assert_text @member.full_name
      assert_selector "label .required-marker", count: 3
      assert_select "Reimbursement method", selected: "Select a method"
      assert_no_select "Reimbursed by", with_options: [ @member.full_name ]
      find("h2").send_keys(:escape)
    end
    assert_no_selector "dialog[open]"
    assert_selector "button:focus", text: "Record manual reimbursement"
    [ 1440, 760, 360, 320 ].each do |width|
      page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: width, height: 900, deviceScaleFactor: 1, mobile: width <= 760)
      assert page.evaluate_script("document.documentElement.scrollWidth <= innerWidth")
      click_button "Record manual reimbursement"
      within "dialog[open]" do
        select @admin_label, from: "Reimbursed by"
        assert_optional_placeholders
        assert find(".signup-modal-content").evaluate_script("this.scrollWidth <= this.clientWidth")
        if width <= 360
          assert_selector ".reimbursement-sender-label", exact_text: @admin_label
          assert find(".reimbursement-sender-label").evaluate_script("this.scrollWidth <= this.clientWidth")
        end
        click_button "Cancel"
      end
      assert_no_selector "dialog[open]"
      assert request.reload.pending?
      assert_nil request.campsite_reimbursement
    end
    click_button "Record manual reimbursement"
    within "dialog[open]" do
      select @admin_label, from: "Reimbursed by"
      select "Other", from: "Reimbursement method"
      fill_in "Date of reimbursement", with: 2.days.from_now.to_date
      find_field("Date of reimbursement").send_keys(:escape, :tab)
      fill_in "Confirmation number", with: "CHECK-103"
      fill_in "Notes", with: "From the club account"
      click_button "Record Reimbursement"
    end
    assert_selector "dialog[open] [role=alert]", text: "Enter a date on or before today."
    assert request.reload.pending?
    within "dialog[open]" do
      assert_select "Reimbursed by", selected: @admin_label
      assert_select "Reimbursement method", selected: "Other"
      assert_field "Confirmation number", with: "CHECK-103"
      assert_field "Notes", with: "From the club account"
      fill_in "Date of reimbursement", with: Date.new(2026, 7, 4)
      find_field("Date of reimbursement").send_keys(:escape, :tab)
      click_button "Record Reimbursement"
    end
    assert_current_path admin_reimbursement_requests_path(status: "paid")
    assert_text "Manual reimbursement recorded. No money was sent."
    assert request.reload.paid?
    assert_equal "manual", request.campsite_reimbursement.attempts.sole.source
    click_link "View details", exact: true
    click_button "Reimbursement Details"
    within "dialog[open]" do
      assert_text "CHECK-103"
      assert_text "From the club account"
      assert_text "Other - Manually Sent"
      click_button "Close"
    end
    assert_no_button "Record manual reimbursement", disabled: :all
    assert_no_button "Deny Reimbursement"
  ensure
    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
  end

  test "manual recording from a filtered list targets the selected row and keeps its page on errors and success" do
    @member.create_payout_destination!(wallet: "paypal", identifier: "test-recipient@example.test", confirmed_at: Time.current)
    payer = User.create!(first_name: "Dana", last_name: "Admin", password: "password", roles: [ roles(:super_admin) ])
    expense = @member.reimbursement_requests.create!(request_type: "club_expense", expense_date: "2026-07-01",
      description: "Club dinner", paid_to: "Summit Market", fees_paid: "35.40", created_at: 2.weeks.ago)
    campsite = @member.reimbursement_requests.create!(campground: campgrounds(:hidden_valley), campsite_number: "72",
      arrival_date: "2026-07-01", checkout_date: "2026-07-03", fees_paid: "75.10", created_at: 1.week.ago,
      field_confirmations: ReimbursementRequest::REVIEW_FIELDS.index_with { @admin.id })
    Admin::ReimbursementRequestsController::PER_PAGE.times do
      @member.reimbursement_requests.create!(request_type: "club_expense", expense_date: "2026-06-30",
        description: "Firewood", fees_paid: "5.00", status: "paid")
    end
    path = admin_reimbursement_requests_path(status: "all", page: 2)
    visit path
    assert_selector ".confirmation-actions a", exact_text: PAYABLE_LABEL, count: 2
    assert_no_selector ".confirmation-actions button, .confirmation-actions form"
    assert_no_selector "[name=manual_version]", visible: :all
    first_row = "#reimbursement_request_#{campsite.id}"
    second_row = "#reimbursement_request_#{expense.id}"
    primary = page.evaluate_script(<<~JS)
      (() => {
        const sample = document.createElement("button")
        sample.className = "button"
        document.body.append(sample)
        const color = getComputedStyle(sample).backgroundColor
        sample.remove()
        return color
      })()
    JS
    [ 1440, 1201, 1024, 981, 760, 360, 320 ].each do |width|
      page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: width, height: 900, deviceScaleFactor: 1, mobile: width <= 760)
      assert page.evaluate_script("document.documentElement.scrollWidth <= innerWidth")
      all(".confirmation-actions a", exact_text: PAYABLE_LABEL, count: 2).each do |button|
        assert button.evaluate_script("this.scrollWidth <= this.clientWidth && this.getBoundingClientRect().right <= innerWidth")
        assert button.evaluate_script("this.closest('.confirmation-stack').childElementCount === 1 && this.scrollHeight <= this.clientHeight")
        assert_equal [ "18px", "10px", "15px" ], button.evaluate_script("[getComputedStyle(this).fontSize, getComputedStyle(this).paddingTop, getComputedStyle(this).paddingLeft]")
        assert_operator button.native.rect.height, :>=, 50
        assert_equal primary, button.evaluate_script("getComputedStyle(this).backgroundColor")
        assert button.evaluate_script(<<~JS), "Split word at #{width}px"
          (() => {
            const text = this.firstChild
            const range = document.createRange()
            range.setStart(text, text.textContent.indexOf("reimbursement"))
            range.setEnd(text, text.textContent.length)
            return range.getClientRects().length === 1
          })()
        JS
      end
      assert find(".table-wrapper").evaluate_script("this.scrollWidth <= this.clientWidth + 1"), "Table overflows at #{width}px"
    end
    within(first_row) { find_link(PAYABLE_LABEL).send_keys(:enter) }
    assert_current_path edit_admin_reimbursement_request_path(campsite, status: "all", page: 2)
    assert_no_selector "dialog[open]"
    click_button "Record manual reimbursement"
    within "dialog[open]" do
      assert_text "Hidden Valley · Campsite #72"
      assert_optional_placeholders
      assert_text "$75.10"
      assert_no_text "Club dinner"
      assert_selector ".manual-reimbursement-summary > div:last-child dd", exact_text: "#{@admin.full_name} (you)"
      assert_no_selector ".requester-account, .reimbursement-copy-icon", visible: :all
      assert_select "Reimbursement method", selected: "PayPal"
      click_button "Cancel"
    end
    assert_no_selector "dialog[open]"
    assert_selector "button:focus", text: "Record manual reimbursement"
    click_link "Back to requests"
    assert_current_path path
    within(second_row) { click_link PAYABLE_LABEL }
    click_button "Record manual reimbursement"
    within "dialog[open]" do
      assert_text "Club dinner"
      assert_text "$35.40"
      assert_no_text "Hidden Valley"
      assert_select "Reimbursement method", selected: "PayPal"
      select "#{payer.full_name} (Site Admin)", from: "Reimbursed by"
      assert_selector ".manual-reimbursement-summary > div:last-child dd", exact_text: "#{@admin.full_name} (you)"
      select "Venmo", from: "Reimbursement method"
      fill_in "Date of reimbursement", with: 2.days.from_now.to_date
      find_field("Date of reimbursement").send_keys(:escape, :tab)
      fill_in "Notes", with: "Sent outside Cragmont"
      click_button "Record Reimbursement"
    end
    assert_selector "dialog[open] [role=alert]", text: "Enter a date on or before today."
    assert_link "Back to requests", href: path, visible: :all
    within "dialog[open]" do
      assert_select "Reimbursement method", selected: "Venmo"
      assert_select "Reimbursed by", selected: "#{payer.full_name} (Site Admin)"
      assert_selector ".manual-reimbursement-summary > div:last-child dd", exact_text: "#{@admin.full_name} (you)"
      assert_field "Notes", with: "Sent outside Cragmont"
      fill_in "Date of reimbursement", with: Date.new(2026, 7, 4)
      find_field("Date of reimbursement").send_keys(:escape, :tab)
      click_button "Record Reimbursement"
    end
    assert_text "Manual reimbursement recorded. No money was sent."
    assert_current_path path
    within(second_row) do
      assert_selector "td[data-label=Status]", text: /paid/i
      assert_no_button "Record manual reimbursement"
      assert_link "View details", exact: true
    end
    assert expense.reload.paid?
    payment = expense.campsite_reimbursement.attempts.sole
    assert_equal [ "venmo", @admin, payer ], [ payment.method, payment.initiated_by, payment.manual_sender ]
    assert_equal "paypal", @member.reload.payout_destination.wallet
    assert campsite.reload.pending?
    assert_nil campsite.campsite_reimbursement
  ensure
    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
  end

  test "recording from a pending list removes a paid campsite and rejects a stale club expense" do
    site = @member.reimbursement_requests.create!(campground: campgrounds(:hidden_valley), campsite_number: "72",
      arrival_date: "2026-07-01", checkout_date: "2026-07-03", fees_paid: "75.10",
      field_confirmations: ReimbursementRequest::REVIEW_FIELDS.index_with { @admin.id })
    expense = @member.reimbursement_requests.create!(request_type: "club_expense", expense_date: "2026-07-01",
      description: "Club dinner", fees_paid: "35.40")
    visit admin_reimbursement_requests_path
    within("#reimbursement_request_#{site.id}") { click_link PAYABLE_LABEL }
    click_button "Record manual reimbursement"
    within "dialog[open]" do
      assert_text "$75.10"
      select @admin_label, from: "Reimbursed by"
      select "Other", from: "Reimbursement method"
      click_button "Record Reimbursement"
    end
    assert_text "Manual reimbursement recorded. No money was sent."
    assert_no_selector "#reimbursement_request_#{site.id}"
    assert site.reload.paid?
    assert_equal 7510, site.reimbursement_attempt.amount_cents
    click_link PAYABLE_LABEL
    click_button "Record manual reimbursement"
    within "dialog[open]" do
      assert_text "$35.40"
      expense.update!(fees_paid: "22")
      select @admin_label, from: "Reimbursed by"
      select "Other", from: "Reimbursement method"
      click_button "Record Reimbursement"
    end
    assert_text "The request or its payment history changed."
    assert_text "$22.00"
    assert expense.reload.pending?
    assert_nil expense.campsite_reimbursement
    click_button "Record manual reimbursement"
    expense.withdrawn!
    within "dialog[open]" do
      select @admin_label, from: "Reimbursed by"
      select "Other", from: "Reimbursement method"
      click_button "Record Reimbursement"
    end
    assert_text "Withdrawn"
    assert_no_button "Record manual reimbursement"
    assert_nil expense.reload.campsite_reimbursement
    assert_no_selector "dialog[open]"
    visit admin_reimbursement_requests_path(status: "withdrawn")
    assert_selector "td[data-label=Status] .status.danger-status", text: /withdrawn/i
    assert_no_button "Record manual reimbursement"
  end

  test "manual recording for a confirmed campsite uses saved values in read-only finance details" do
    record = @member.reimbursement_requests.create!(campground: campgrounds(:hidden_valley), campsite_number: "72",
      arrival_date: "2026-07-01", checkout_date: "2026-07-03", fees_paid: "75.10")
    visit edit_admin_reimbursement_request_path(record)
    assert_no_button "Record manual reimbursement", disabled: :all
    record.update!(field_confirmations: record.review_fields.index_with { @admin.id })
    visit edit_admin_reimbursement_request_path(record)
    click_button "Record manual reimbursement"
    within "dialog[open]" do
      assert_text "Hidden Valley · Campsite #72"
      assert_text "$75.10"
      click_button "Cancel"
    end
    assert_no_field "Fees paid", disabled: :all
    assert_no_selector ".confirmation-row"
    assert_button "Record manual reimbursement"
    assert record.reload.pending?
    assert_equal 7510, record.registration_fee_cents
  end

  private

  def assert_optional_placeholders
    assert_field "Confirmation number", placeholder: "Optional: This is the PayPal or Venmo confirmation number"
    assert_field "Notes", placeholder: "Optional"
    assert_selector "input[name$='[manual_reference]']:optional"
    assert_selector "textarea[name$='[registration_reimbursement_notes]']:optional"
  end
end

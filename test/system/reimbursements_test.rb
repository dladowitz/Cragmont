require "application_system_test_case"

class ReimbursementsTest < ApplicationSystemTestCase
  test "the reimbursement account appears above the request history at every width" do
    user = users(:sam)
    user.create_payout_destination!(wallet: "paypal", identifier: "wallet@example.com", confirmed_at: Time.current)
    user.reimbursement_requests.create!(campground: campgrounds(:hidden_valley),
      arrival_date: "2026-07-01", checkout_date: "2026-07-03", fees_paid: "45.25")
    log_in_as(user)
    visit reimbursements_path
    [ 360, 760, 1440 ].each do |width|
      page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: width, height: 900, deviceScaleFactor: 1, mobile: false)
      account = find(".reimbursement-account", text: "wallet@example.com").native.rect
      assert_operator account.y + account.height, :<=, find(".reimbursement-request-group").native.rect.y
      assert page.evaluate_script("document.documentElement.scrollWidth <= innerWidth")
      if width == 360
        within(".request-status-links") { click_link "Paid" }
        assert_current_path reimbursements_path(status: "paid")
        assert_text "No paid reimbursement requests."
        assert_text "wallet@example.com"
        within(".request-status-links") { click_link "All" }
        assert_current_path reimbursements_path(status: "all")
      end
    end
    select "Pending", from: "Status"
    assert_current_path reimbursements_path(status: "pending")
    assert_selector ".reimbursement-request-group h2", text: "Pending"
  ensure
    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
  end

  test "finance can filter requests directly on mobile and keep the status on desktop" do
    users(:alex).roles = [ roles(:platform_admin) ]
    log_in_as(users(:alex))
    visit admin_reimbursement_requests_path
    browser = page.driver.browser
    [ 320, 360, 375, 393, 760 ].each do |width|
      browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: width, height: 844, deviceScaleFactor: 1, mobile: true)
      assert_no_select "Status"
      within ".request-status-links" do
        assert_selector "a[aria-current=page]", text: "Pending"
        all("a", count: 4).each do |link|
          assert_operator link.native.rect.height, :>=, 44
          assert_operator link.native.rect.width, :>=, 44
        end
      end
      assert page.evaluate_script("document.documentElement.scrollWidth <= innerWidth")
    end
    find(".request-status-links a", text: "Paid").send_keys(:enter)
    assert_current_path admin_reimbursement_requests_path(status: "paid")
    assert_selector ".request-status-links a[aria-current=page]", text: "Paid"
    browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
    assert_no_selector ".request-status-links"
    assert_select "Status", selected: "Paid"
  ensure
    browser&.execute_cdp("Emulation.clearDeviceMetricsOverride")
  end

  test "finance can cancel or deny a request and read the reason on its row" do
    record = users(:sam).reimbursement_requests.create!(campground: campgrounds(:hidden_valley),
      arrival_date: "2026-07-01", checkout_date: "2026-07-03", fees_paid: "45.25")
    users(:alex).roles = [ roles(:platform_admin) ]
    log_in_as(users(:alex))
    visit edit_admin_reimbursement_request_path(record, status: "all")
    click_button "Deny Reimbursement"
    within "dialog[open]" do
      assert_text "The requester will see exactly what you write."
      assert_selector "textarea[required][aria-describedby='denial-visibility']"
      click_button "Cancel"
    end
    assert_no_selector "dialog[open]"
    assert record.reload.pending?
    click_button "Deny Reimbursement"
    within "dialog[open]" do
      fill_in "Denial reason", with: "Duplicate of reservation #42"
      click_button "Confirm Denial"
    end
    assert_current_path admin_reimbursement_requests_path(status: "all")
    within "#reimbursement_request_#{record.id}" do
      assert_text /denied/i
      click_button "Show Denial Reason"
      within "dialog[open]" do
        assert_text users(:alex).full_name
        assert_text record.reload.denied_at.in_time_zone(TripCalendar::TIME_ZONE).to_date.to_fs(:long)
        assert_text "Duplicate of reservation #42"
        click_button "Close"
      end
      assert_no_selector "dialog[open]"
    end
  end

  test "requesters see only their denial reason without admin details" do
    attributes = { campground: campgrounds(:hidden_valley), arrival_date: "2026-07-01", checkout_date: "2026-07-03",
      fees_paid: "45.25", status: "denied", denied_by: users(:alex), denied_at: Time.utc(2026, 12, 12, 2) }
    users(:sam).reimbursement_requests.create!(attributes.merge(denial_reason: "Duplicate reservation"))
    users(:alex).reimbursement_requests.create!(attributes.merge(denial_reason: "Another member's reason"))
    log_in_as(users(:sam))
    visit reimbursements_path
    assert_no_text :all, "Another member's reason"
    click_button "Show Denial Reason"
    within "dialog[open]" do
      assert_text "Duplicate reservation"
      assert_text "Denied on"
      assert_text "December 11, 2026"
      assert_no_text users(:alex).full_name
      assert_no_text "Denied by"
      click_button "Close"
    end
    assert_no_selector "dialog[open]"
  end

  test "incomplete confirmations explain the disabled payout on focus and hover" do
    users(:sam).reimbursement_requests.create!(campground: campgrounds(:hidden_valley),
      arrival_date: "2026-07-01", checkout_date: "2026-07-03", fees_paid: "45.25")
    users(:alex).roles = [ roles(:platform_admin) ]
    log_in_as(users(:alex))
    visit admin_reimbursement_requests_path
    tooltip = find(".disabled-tooltip[aria-label='All fields must be confirmed']")
    assert_button "Review & Send Reimbursement", disabled: true
    find_link("Confirm Campsite Details").send_keys(:tab)
    assert_selector ".disabled-tooltip:focus"
    tooltip.send_keys(:tab)
    tooltip.hover
    assert_selector ".disabled-tooltip:hover"
    assert_equal '"All fields must be confirmed"', tooltip.evaluate_script("getComputedStyle(this, '::after').content")
  end

  test "confirmation actions fit their buttons and align across screen sizes" do
    record = users(:sam).reimbursement_requests.create!(campground: campgrounds(:hidden_valley),
      arrival_date: "2026-07-01", checkout_date: "2026-07-03", fees_paid: "144.00",
      field_confirmations: ReimbursementRequest::REVIEW_FIELDS.index_with { users(:alex).id })
    users(:alex).roles = [ roles(:platform_admin) ]
    log_in_as(users(:alex))
    visit admin_reimbursement_requests_path
    [ 1440, 1024, 360 ].each do |width|
      page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: width, height: 900, deviceScaleFactor: 1, mobile: false)
      within "#reimbursement_request_#{record.id}" do
        buttons = all(".confirmation-actions a.button", count: 2)
        assert_equal 1, buttons.map { |button| button.native.rect.width }.uniq.size
        buttons.each do |button|
          assert button.evaluate_script("this.scrollWidth <= this.clientWidth && this.scrollHeight <= this.clientHeight")
        end
      end
      assert_operator page.evaluate_script("document.documentElement.scrollWidth - innerWidth"), :<=, 0
    end
  ensure
    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
  end

  test "admin adds a requested campsite to a published trip on mobile" do
    trip = trips(:yosemite)
    record = users(:sam).reimbursement_requests.create!(campground: campgrounds(:hidden_valley),
      arrival_date: trip.start_date, checkout_date: trip.end_date, fees_paid: "45.25")
    users(:alex).roles = [ roles(:platform_admin) ]
    log_in_as(users(:alex))
    page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: 360, height: 900, deviceScaleFactor: 1, mobile: false)
    visit admin_reimbursement_requests_path
    assert_no_link "Add to trip"
    click_link "Confirm Campsite Details"
    assert_text "Sam Lee"
    assert_text "No receipt attached"
    assert_operator page.evaluate_script("document.documentElement.scrollWidth - innerWidth"), :<=, 0
    all(".confirmation-row input[type=checkbox]", count: 7).each do |field|
      field.check
      assert_no_selector ".confirmation-row input[type=checkbox]:disabled"
    end
    assert_text "7 of 7 checked"
    assert_empty record.reload.field_confirmations
    assert_no_link "Back to requests"
    click_button "Save"
    assert_link "Add to trip"
    assert_no_text "All fields confirmed"
    click_link "Add to trip"
    select trip.name, from: "Camping trip"
    fill_in "Campsite #", with: "B5"
    fill_in "Participant capacity", with: "6"
    fill_in "Car capacity", with: "2"
    click_button "Add campsite"
    assert_selector ".admin-campsite-card", text: "B5"
    assert_selector "#admin-campsite-#{record.reload.campsite_id}", text: "B5"
    visit admin_reimbursement_requests_path
    assert_link "View Campsite Details"
    assert_no_link "View campsite"
    assert_text "A confirmed reimbursement account is required."
    assert_no_link "Add to trip"
  ensure
    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
  end

  test "editing preserves saved and newly checked confirmations" do
    record = users(:sam).reimbursement_requests.create!(campground: campgrounds(:hidden_valley),
      campsite_number: "065", registration_number: "R-1", arrival_date: "2026-07-01", checkout_date: "2026-07-03",
      fees_paid: "144.00", field_confirmations: { "campground" => users(:alex).id, "location" => users(:alex).id })
    record.receipts.attach(io: File.open(Rails.root.join("public/icon.png")), filename: "receipt.png", content_type: "image/png")
    users(:alex).roles = [ roles(:platform_admin) ]
    log_in_as(users(:alex))
    visit edit_admin_reimbursement_request_path(record)
    assert_selector ".confirmation-row .currency-field span", text: "$"
    assert_text "1 of 7 confirmed"
    assert_field "Fees paid", with: "144.00"
    fill_in "Fees paid", with: "125.5"
    select "Upper Pines — Yosemite National Park", from: "Campground"
    assert_field "Fees paid", with: "125.50"
    assert_checked_field "confirm_campground"
    assert_no_selector "#confirm_location", visible: :all
    fill_in "Campsite #", with: "066"
    check "confirm_campsite_number"
    assert_not record.reload.field_confirmations.key?("campsite_number")
    fill_in "Campsite #", with: "067"
    assert_checked_field "confirm_campsite_number"
    click_button "Save"
    assert_text "Campsite review saved"
    assert_equal campgrounds(:upper_pines), record.reload.campground
    assert_equal "067", record.campsite_number
    assert_equal %w[campground campsite_number], record.field_confirmations.keys.sort
  end

  test "finance can filter requests and open member receipts on desktop and mobile" do
    record = users(:sam).reimbursement_requests.create!(campground: campgrounds(:hidden_valley), campsite_number: "B12", registration_number: "00023-A",
      arrival_date: "2026-07-01", checkout_date: "2026-07-03", fees_paid: "45.25")
    tall_receipt = Vips::Image.black(500, 1800).write_to_buffer(".png")
    record.receipts.attach(io: StringIO.new(tall_receipt), filename: "receipt.png", content_type: "image/png")
    record.receipts.attach(io: StringIO.new(tall_receipt), filename: "second.png", content_type: "image/png")
    users(:alex).roles = [ roles(:platform_admin) ]
    log_in_as(users(:alex))
    visit admin_finances_path
    click_link "Reimbursement Requests"
    [ 1440, 360 ].each do |width|
      page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: width, height: 900, deviceScaleFactor: 1, mobile: false)
      width == 360 ? click_link("Denied") : select("Denied", from: "Status")
      assert_text "No denied reimbursement requests."
      width == 360 ? click_link("All") : select("All", from: "Status")
      assert_text "Sam Lee"
      assert_selector "td[data-label='Campsite #']", text: "B12"
      assert_text(width == 360 ? "$49.50" : "$45.25")
      assert_operator page.evaluate_script("document.documentElement.scrollWidth - innerWidth"), :<=, 0
      assert_no_link "Receipt 1"
      click_link "Confirm Campsite Details"
      assert_field "Checkout", with: "2026-07-03"
      assert_field "Registration #", with: "00023-A"
      assert_text "Compare each field"
      assert_selector ".confirmation-receipts + .confirmation-admins", text: "Fields last confirmed by:"
      assert_operator find(".confirmation-admins").native.rect.y, :>, find(".confirmation-preview").evaluate_script("this.getBoundingClientRect().bottom + scrollY")
      assert_selector ".confirmation-preview img[alt^='Receipt 1']"
      click_button "Receipt 2"
      assert_selector ".confirmation-preview img[alt^='Receipt 2']"
      assert_operator page.evaluate_script("document.documentElement.scrollWidth - innerWidth"), :<=, 0
      check "confirm_fees_paid"
      fill_in "Fees paid", with: width == 360 ? "45.25" : "49.50"
      assert_checked_field "confirm_fees_paid"
      check "confirm_user"
      assert_text "2 of 7 checked · Unsaved changes"
      assert_empty record.reload.field_confirmations
      click_button "Save"
      assert_text "2 of 7 confirmed"
      if width == 360
        assert_selector ".request-status-links a[aria-current=page]", text: "All"
      else
        assert_equal "all", find_field("Status").value
      end
      click_link "Confirm Campsite Details"
      assert_checked_field "confirm_fees_paid"
      assert_checked_field "confirm_user"
      uncheck "confirm_user"
      fill_in "Fees paid", with: "99.99"
      click_link "Cancel"
      assert_text "2 of 7 confirmed"
      assert_text(width == 360 ? "$45.25" : "$49.50")
      click_link "Confirm Campsite Details"
      uncheck "confirm_user"
      uncheck "confirm_fees_paid"
      click_button "Save"
      assert_text "0 of 7 confirmed"
    end
  ensure
    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
  end

  test "checkout opens in the arrival month and preserves a selected checkout" do
    log_in_as(users(:sam))
    visit new_reimbursement_path
    arrival = Date.current.next_year.end_of_month
    fill_in "Arrival Date", with: arrival
    assert_field "Checkout Date", with: ""

    checkout = find_field("Checkout Date")
    checkout.click
    assert_field "Checkout Date", with: arrival.iso8601
    checkout.send_keys(:escape, :tab)

    fill_in "Checkout Date", with: arrival.tomorrow
    checkout.click
    assert_field "Checkout Date", with: arrival.tomorrow.iso8601
  end

  test "submitting a Yosemite request saves the receipt images and returns to Reimbursements" do
    log_in_as(users(:sam))
    visit new_reimbursement_path
    select "Upper Pines — Yosemite National Park", from: "Campground"
    fill_in "Arrival Date", with: Date.new(2026, 7, 1)
    fill_in "Checkout Date", with: Date.new(2026, 7, 3)
    fill_in "Campsite #", with: "007A"
    fill_in "Registration #", with: "000123-ABC"
    assert_selector ".currency-field span", text: "$"
    assert_selector ".currency-field span + input#reimbursement_request_fees_paid"
    fill_in "Fees Paid", with: "84.25"
    attach_file "Confirmation receipt images", [ Rails.root.join("public/icon.png"),
      Rails.root.join("app/assets/images/trip-reports/2026-08-14-tuolumne.jpg") ].map(&:to_s)
    click_button "Submit request"
    assert_current_path reimbursements_path
    assert_text "Your campsite reimbursement request was submitted."
    record = users(:sam).reimbursement_requests.sole
    assert_equal "000123-ABC", record.registration_number
    assert_equal Date.new(2026, 7, 1), record.arrival_date
    assert_equal 2, record.receipts.count
    assert_no_link "My Reimbursement Requests"
    assert_link "Manage reimbursement account"
    assert_selector "h2", exact_text: "Pending"
    assert_text "Upper Pines"
    assert_text "Campsite #007A"
    assert_text "Yosemite National Park"
    assert_text "000123-ABC"
    assert_text "$84.25"
    click_link "Receipt 1"
    within "dialog[open]" do
      assert_selector "h2", text: "Receipt 1"
      assert_selector "img[alt='Receipt 1 for Upper Pines']" do |img|
        img.evaluate_script("this.naturalWidth > 0")
      end
      click_button "Close"
    end
    assert_no_selector "dialog[open]"
    assert_current_path reimbursements_path
    page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: 360, height: 900, deviceScaleFactor: 1, mobile: false)
    assert_operator page.evaluate_script("document.documentElement.scrollWidth - innerWidth"), :<=, 0
    click_link "Receipt 2"
    assert_selector "dialog[open] img[alt='Receipt 2 for Upper Pines']" do |img|
      img.evaluate_script("this.naturalWidth > 0 && this.getBoundingClientRect().right <= innerWidth")
    end
    find("dialog[open] button", text: "Close").send_keys(:escape)
    assert_no_selector "dialog[open]"
    assert_current_path reimbursements_path
    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
    assert_equal File.binread(Rails.root.join("public/icon.png")), record.receipts.find { |image| image.content_type == "image/png" }.download
  end

  test "the selected campground controls required fields on mobile and desktop" do
    log_in_as(users(:sam))
    [ 360, 1440 ].each do |width|
      page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: width, height: 900, deviceScaleFactor: 1, mobile: false)
      visit reimbursements_path
      click_link "Request Campsite Reimbursement"
      assert_current_path new_reimbursement_path
      assert_selector "h1", exact_text: "Request Campsite Reimbursement"
      assert_selector "form .required-marker", count: 4
      select "Upper Pines — Yosemite National Park", from: "Campground"
      assert_selector "form .required-marker", count: 7
      assert_selector "input[type=file][multiple][required]"
      assert_selector "input[type=text][required]", count: 2
      assert_operator page.evaluate_script("document.documentElement.scrollWidth - innerWidth"), :<=, 0
      select "Hidden Valley — Joshua Tree National Park", from: "Campground"
      assert_no_selector "input[type=file][required], input[type=text][required]"
      assert_selector "form .required-marker", count: 4
      click_link "Cancel"
      assert_current_path reimbursements_path
    end
  ensure
    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
  end
end

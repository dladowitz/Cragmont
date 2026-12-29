require "application_system_test_case"

class MyCampsitesTest < ApplicationSystemTestCase
  setup do
    @payer = User.create!(first_name: "Pat", last_name: "Climber", password: "password", roles: [ roles(:finance_admin) ])
  end

  test "holder can open a hidden cancellation from the alert or the campsite row on phone and desktop" do
    user = users(:sam)
    site = campsites(:jtree_a)
    site.update!(registered_by: user, registration_fee_cents: 5000)
    user.reimbursement_requests.create!(campsite: site, campground: site.campground, campsite_number: site.site_number,
      arrival_date: site.arrival_date, checkout_date: site.checkout_date, fees_paid: "50",
      field_confirmations: ReimbursementRequest::REVIEW_FIELDS.index_with { @payer.id })
    CampsiteCancellation.insert!({ campsite_id: site.id, holder_id: user.id, requested_by_id: @payer.id,
      reimbursed_cents: 0, estimated_cents: 0 })
    path = my_campsite_cancellation_path(site)
    log_in_as user
    [ 320, 360, 540, 760, 1440 ].each do |width|
      page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: width, height: 800,
        deviceScaleFactor: 1, mobile: width <= 760)
      visit my_campsites_path
      assert_selector ".profile-campsite-filters a[aria-current]", text: /All\s*1/
      assert_equal [ "All", "Not reimbursed", "Reimbursed", "Cancellations" ],
        all(".profile-campsite-filters .button span:first-child", count: 4).map { |label| label.text(:all).strip }
      attention_badge = find(".campsite-task > .status")
      row_badge = find(".profile-campsite .status", text: /cancellation requested/i)
      %w[font-size padding-top padding-right padding-bottom padding-left].each do |property|
        assert_in_delta row_badge.native.css_value(property).to_f * 1.2,
          attention_badge.native.css_value(property).to_f, 0.01, "#{property} at #{width}px"
      end
      assert attention_badge.evaluate_script("this.scrollWidth <= this.clientWidth && this.scrollHeight <= this.clientHeight")
      find(".profile-campsite-filters a", text: /Not reimbursed\s*0/).send_keys(:enter)
      assert_selector ".profile-campsite-filters a[aria-current]", text: /Not reimbursed\s*0/
      assert_selector "h2#campsite-tasks-heading", text: "Campsites requiring attention"
      assert_selector ".campsite-task .status", count: 1, text: /cancellation requested/i
      assert find(".campsite-task").evaluate_script(<<~JS), "Badge spacing at #{width}px"
        (() => {
          const heading = this.previousElementSibling.getBoundingClientRect()
          const badge = this.firstElementChild.getBoundingClientRect()
          const row = this.getBoundingClientRect()
          return parseFloat(getComputedStyle(this).borderTopWidth) >= 1 &&
            row.top >= heading.bottom + 12 && badge.top >= row.top + 12 &&
            badge.bottom <= this.querySelector("h3").getBoundingClientRect().top &&
            this.scrollWidth <= this.clientWidth
        })()
      JS
      assert_no_selector ".profile-campsite"
      assert_link "Please cancel this campsite", href: path
      assert page.evaluate_script("document.documentElement.scrollWidth <= innerWidth")
      all(".profile-campsite-filters a", count: 4).each do |link|
        assert_operator link.native.rect.height, :>=, 44
        assert link.evaluate_script("this.scrollWidth <= this.clientWidth")
      end
      attention = find(".campsite-tasks").evaluate_script("this.outerHTML")
      [ /Reimbursed\s*0/, /All\s*1/, /Not reimbursed\s*0/, /Cancellations\s*1/ ].each do |tab|
        find(".profile-campsite-filters a", text: tab).send_keys(:enter)
        assert_selector ".profile-campsite-filters a[aria-current]:focus", text: tab
        assert_equal attention, find(".campsite-tasks").evaluate_script("this.outerHTML")
        assert page.evaluate_script("document.documentElement.scrollWidth <= innerWidth")
      end
      assert_no_text "Check with Finance"
      assert_no_text "Confirm cancellation"
      assert_link "Recreation.gov", href: CampsiteCancellation::RESERVATIONS_URL
      assert page.evaluate_script("document.documentElement.scrollWidth <= innerWidth")
      link = find("#payment_campsite_#{site.id} .profile-campsite-club a[href='#{path}']", text: "Please cancel this campsite")
      assert_operator link.native.rect.height, :>=, 44
      link.send_keys(:enter)
      assert_current_path path
      assert_selector "h1.page-title-with-icon", text: "Campsite cancellation"
      assert_button "I canceled on Recreation.gov"
      assert page.evaluate_script("document.documentElement.scrollWidth <= innerWidth")
      assert_nil site.reload.campsite_cancellation.confirmed_at
    end
    visit my_campsites_path(campsite_filter: "reimbursed")
    click_link "Please cancel this campsite"
    assert_current_path path
    click_button "I canceled on Recreation.gov"
    within("dialog[open]") { click_button "Confirm cancellation" }
    assert_text "No repayment is due."
    visit my_campsites_path(campsite_filter: "cancellations")
    assert_no_selector ".campsite-task"
    assert_no_link "Please cancel this campsite"
    assert_link "Request cancellation fee"
    page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: 320, height: 640,
      deviceScaleFactor: 1, mobile: true)
    badge = find(".campsite-request-denied.danger-status", text: /reimbursement denied/i)
    assert badge.evaluate_script("this.scrollWidth <= this.clientWidth")
    assert page.evaluate_script("document.documentElement.scrollWidth <= innerWidth")
    assert_no_text "The campsite has been canceled."
    find(".campsite-details-trigger").click
    within "dialog[open]" do
      assert_selector "dt", exact_text: "Denial reason"
      assert_selector ".denial-reason", exact_text: "The campsite has been canceled."
      assert_no_text "Cancellation fee request denied"
      assert find(".confirmation-modal-content").evaluate_script("this.scrollWidth <= this.clientWidth")
      click_button "Close"
    end
    assert_selector ".campsite-details-trigger:focus"
    find(".profile-campsite-filters a", text: /All\s*1/).click
    assert_selector ".profile-campsite-filters a[aria-current]", text: /All\s*1/
    assert_selector ".campsite-request-denied", text: /reimbursement denied/i
  ensure
    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
  end

  test "a member can cancel, correct and confirm a report beside a denied reservation" do
    user = users(:alex)
    denied = campsites(:jtree_a)
    denied.update!(registered_by: user, registration_fee_cents: 5000)
    submitted = user.reimbursement_requests.create!(campsite: denied, campground: denied.campground,
      campsite_number: denied.site_number, arrival_date: denied.arrival_date, checkout_date: denied.checkout_date,
      fees_paid: "50.00", status: "denied", denial_reason: "Not eligible")
    former = User.create!(first_name: "Former", last_name: "Sender", password: "password")
    log_in_as user
    [ 320, 360, 760, 1440 ].each do |width|
      assign_role(former, :trip_admin)
      site = denied.dup
      site.update!(site_number: "B-#{width}", registration_number: "RES-" + "X" * 60)
      page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: width, height: 720,
        deviceScaleFactor: 1, mobile: width <= 760)
      visit my_campsites_path(campsite_filter: "all")
      assert_text "These are campsites you reserved and paid for on behalf of Cragmont. You should be reimbursed for them."
      assert_link "Contact Help", href: new_help_request_path
      assert find(".campsite-help").evaluate_script("this.scrollWidth <= this.clientWidth")
      assert_selector ".profile-campsite .status.danger-status", text: /request denied/i, count: 1
      assert_no_selector "#payment_campsite_#{denied.id} button"
      assert_selector ".campsite-number span[aria-hidden='true']", text: "Reservation #"
      assert_text site.registration_number
      assert_site_line(find("#payment_campsite_#{site.id} .profile-campsite-site", text: "Campsite #B-#{width}"), width)
      assert page.evaluate_script("document.documentElement.scrollWidth <= innerWidth")
      trigger = "#receipt_campsite_#{site.id}"
      find(trigger).send_keys(:enter)
      assert_selector "dialog[open] select[required]:focus"
      page.send_keys :escape
      assert_selector "#{trigger}:focus"
      find(trigger).click
      within "dialog[open]" do
        assert_text "Hidden Valley · Campsite #B-#{width}"
        assert_text "Confirm reimbursement."
        assert_selector ".campsite-number span[aria-hidden='true']", text: "Reservation #"
        assert_text site.registration_number
        assert_no_text "blocks another payment"
        assert_selector "h3", text: "Mark as reimbursed: $50.00"
        assert_text "Use the Help link for corrections."
        assert_selector "label .required-marker", count: 3
        assert_selector "select[required]", count: 2
        assert_selector "input[type=date][required]"
        assert_no_selector "option[value=check]", visible: :all
        notes = find_field("Notes", exact: true, placeholder: "optional, visible to admins")
        assert notes.evaluate_script("!this.required && this.scrollWidth <= this.clientWidth && this.scrollHeight <= this.clientHeight")
        assert find(".confirmation-modal-content").evaluate_script("this.scrollWidth <= this.clientWidth")
        select "Pat Climber", from: "Who paid you?"
        fill_in "Notes", with: "Keep this"
      end
      if width == 320
        help = window_opened_by { find("dialog[open] a", text: "Help").click }
        within_window(help) { assert_current_path new_help_request_path }
        help.close
        assert_field "Notes", with: "Keep this"
        assert_equal @payer.id.to_s, find_field("Who paid you?").value
      end
      within "dialog[open]" do
        click_button "Cancel"
      end
      assert_selector "#{trigger}:focus"
      assert_nil site.reload.reimbursement_attempt
      find(trigger).click
      within "dialog[open]" do
        assert_equal "", find_field("Who paid you?").value
        click_button "Mark as reimbursed"
        assert_selector "select:invalid"
        select "Former Sender", from: "Who paid you?"
        former.roles.clear
        select "Venmo", from: "Payment method"
        fill_in "Date of reimbursement", with: Date.new(2026, 1, 2)
        fill_in "Notes", with: "Received in full"
        click_button "Mark as reimbursed"
        assert_selector "[role=alert]", text: "Select a current admin"
        assert_equal "venmo", find_field("Payment method").value
        assert_field "Notes", with: "Received in full"
        assert_field "Date of reimbursement", with: "2026-01-02"
        select "Pat Climber", from: "Who paid you?"
        click_button "Mark as reimbursed"
      end
      row = "#payment_campsite_#{site.id}"
      assert_selector "#{row} .campsite-paid:focus"
      [ find("#{row} .campsite-paid"), find(".campsite-request-denied") ].each do |badge|
        assert_in_delta 14.4, badge.native.css_value("font-size").to_f, 0.01
        assert_in_delta 3.75, badge.native.css_value("padding-top").to_f, 0.01
        assert_in_delta 8.75, badge.native.css_value("padding-left").to_f, 0.01
        assert badge.evaluate_script(<<~JS), "Badge overflow at #{width}px"
          this.scrollWidth <= this.clientWidth && this.scrollHeight <= this.clientHeight &&
            this.getBoundingClientRect().right <= this.closest(".profile-campsite-club").getBoundingClientRect().right + 1
        JS
      end
      page.refresh
      within(row) { assert_report_details(user, "Received in full", "Pat Climber", "Venmo", amount: "$50.00") }
      assert_selector "#{row} time", exact_text: "1/2/26"
      assert_no_selector "#{row} button", text: "Edit reimbursement", visible: :all
      assert_selector "#{row} .campsite-report-actions > .campsite-receipt > button", text: "Mark as not reimbursed"
      assert submitted.reload.denied?
      assert page.evaluate_script("document.documentElement.scrollWidth <= innerWidth")
    end
  ensure
    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
  end

  test "the holder withdraws and reports again at phone and desktop widths" do
    user = users(:sam)
    log_in_as user
    [ 320, 360, 760, 761, 1440 ].each do |width|
      site = campsites(:jtree_a).dup
      site.update!(registered_by: user, registration_fee_cents: 1050, site_number: "S#{width}")
      request = user.reimbursement_requests.create!(campsite: site, campground: site.campground, campsite_number: site.site_number,
        arrival_date: site.arrival_date, checkout_date: site.checkout_date, fees_paid: "10.50",
        field_confirmations: ReimbursementRequest::REVIEW_FIELDS.index_with { @payer.id })
      CampsiteReimbursementPayment.new(site, user).report_received!(version: site.reload.member_reimbursement_version,
        sender_id: @payer.id, method: "paypal", date: "2026-01-02", notes: "Original")
      page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: width, height: 720,
        deviceScaleFactor: 1, mobile: width <= 760)
      visit my_campsites_path(campsite_filter: "reimbursed")
      assert_report_details(user, "Original", @payer.full_name, "PayPal")
      assert page.evaluate_script("document.documentElement.scrollWidth <= innerWidth")
      trigger = "#receipt_campsite_#{site.id}"
      assert_no_selector trigger, visible: :all
      assert_no_button "Edit reimbursement", visible: :all
      assert_selector ".campsite-report-actions > .campsite-receipt > button", count: 1
      undo = "#retract_campsite_#{site.id}"
      reversal = find(undo).native
      details = find(".campsite-details-trigger").native
      assert_operator reversal.rect.height, :>=, 44
      assert_operator reversal.rect.y, :>=, details.rect.y + details.rect.height - 1
      assert_in_delta details.rect.x + details.rect.width, reversal.rect.x + reversal.rect.width, 1
      if width > 760
        assert_equal "0px", reversal.css_value("border-top-width")
        %w[font-size font-weight line-height color text-decoration-line text-underline-offset].each do |property|
          assert_equal details.css_value(property), reversal.css_value(property), "#{property} at #{width}px"
        end
      else
        assert_equal "1px", reversal.css_value("border-top-width")
        assert_in_delta find(".profile-campsite-club").native.rect.width, reversal.rect.width, 1
      end
      find(undo).send_keys(:enter)
      assert_selector "dialog[open] button:focus", text: "Cancel"
      within "dialog[open]" do
        assert_selector "h3", exact_text: "Mark as not reimbursed?"
        assert_selector "strong", text: site.site_number
        assert_selector "p", count: 1, text: site.arrival_date.strftime("%b %-d")
        assert_no_selector ".receipt-effect", visible: :all
      end
      page.send_keys :escape
      assert_selector "#{undo}:focus"
      find(undo).click
      within("dialog[open]") { click_button "Cancel" }
      assert_selector "#{undo}:focus"
      assert request.reload.paid?
      find(undo).click
      within "dialog[open]" do
        assert find(".confirmation-modal-content").evaluate_script("this.scrollWidth <= this.clientWidth")
        click_button "Mark as not reimbursed"
      end
      assert_selector ".profile-campsite-filters a[aria-current]:focus", text: /Reimbursed\s*0/
      assert request.reload.pending?
      assert_no_selector ".campsite-paid"
      visit my_campsites_path(campsite_filter: "not_reimbursed")
      find(trigger, text: "Mark as reimbursed").send_keys(:enter)
      within "dialog[open]" do
        assert_text "Mark as reimbursed: $10.50"
        assert_select "Who paid you?", selected: "Select an admin"
        assert_select "Payment method", selected: "Select a method"
        assert_field "Notes", with: ""
        select users(:alex).full_name, from: "Who paid you?"
        select "Venmo", from: "Payment method"
        fill_in "Date of reimbursement", with: Date.new(2026, 1, 3)
        fill_in "Notes", with: "Corrected"
        click_button "Mark as reimbursed"
      end
      assert_no_selector trigger
      assert request.reload.paid?
      visit my_campsites_path(campsite_filter: "reimbursed")
      assert_report_details(user, "Corrected", "Alex Rivera", "Venmo")
      assert_selector "time", exact_text: "1/3/26"
      assert_no_button "Edit reimbursement", visible: :all
      assert_equal %w[retracted succeeded], site.reload.campsite_reimbursement.attempts.reorder(:id).pluck(:status)
      find(undo).click
      within("dialog[open]") { click_button "Mark as not reimbursed" }
      assert_no_selector undo
    end
  ensure
    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
  end

  test "campground links open public past and upcoming trips outside the filter frame" do
    holder = users(:sam)
    past = campsites(:yosemite_a)
    future = campsites(:jtree_a)
    past.trip.update!(status: "archived")
    future.trip.update!(status: "published")
    [ past, future ].each { |site| site.update!(registered_by: holder, registration_fee_cents: 1500) }
    travel_to Time.utc(2026, 9, 15, 19) do
      log_in_as holder
      [ 320, 1440 ].each do |width|
        page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: width, height: 850,
          deviceScaleFactor: 1, mobile: width == 320)
        [ past, future ].each do |site|
          visit my_campsites_path
          assert page.evaluate_script("document.documentElement.scrollWidth <= innerWidth")
          link = find_link(site.campground.name, href: trip_path(site.trip))
          link.click
          assert_current_path trip_path(site.trip)
          assert_selector "h1.public-trip-title", text: site.trip.name
        end
      end
    end
  ensure
    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
  end

  test "My Finances and the profile shortcut open all reservations on phones and desktop" do
    site = campsites(:yosemite_a)
    site.update!(registered_by: users(:sam), registration_fee_cents: 4200, registration_number: "415-555-0123")
    phone_policy = "head meta[name='format-detection'][content='telephone=no']"
    log_in_as users(:sam)
    [ 320, 360, 760, 761, 980, 1440 ].each do |width|
      page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: width, height: 850,
        deviceScaleFactor: 1, mobile: width <= 760)
      visit profile_path
      assert_no_selector ".profile-campsite"
      assert_selector phone_policy, visible: :all, count: 1
      find("label.public-nav-toggle").click if width <= 760
      find(".account-nav > summary").send_keys(:enter)
      find(".my-finances-nav summary").send_keys(:enter)
      assert_selector ".my-finances-nav[open]"
      assert page.evaluate_script("document.documentElement.scrollWidth <= innerWidth")
      assert_no_link "Reimbursement account"
      assert_equal [ "Campsite reservations", "Reimbursements" ], all(".my-finances-nav a", count: 2).map(&:text)
      within ".my-finances-nav" do
        assert_link "Campsite reservations", exact: true, href: my_campsites_path
        assert_link "Reimbursements", exact: true, href: reimbursements_path
      end
      all(".my-finances-nav a").each do |link|
        assert link.evaluate_script("this.scrollWidth <= this.clientWidth")
        assert_operator link.native.rect.height, :>=, 44
        assert link.evaluate_script("this.getBoundingClientRect().left >= 0 && this.getBoundingClientRect().right <= innerWidth")
      end
      find(".my-finances-nav summary").send_keys(:escape)
      assert_selector ".my-finances-nav summary:focus"
      find(".my-finances-nav summary").click
      within(".my-finances-nav") { click_link "Campsite reservations" }
      assert_current_path my_campsites_path
      assert_selector ".profile-campsite-filters a[aria-current]", text: /All\s*1/
      assert_selector phone_policy, visible: :all, count: 1
      assert_selector ".campsite-number", text: site.registration_number
      assert_reservation_line(site.registration_number)
      assert_link site.registration_number, href: CampsiteCancellation::RESERVATIONS_URL
      assert_no_selector ".campsite-number a[href^='tel:']", visible: :all
      assert_text "$42.00"
      visit profile_path
      within ".profile-finance-links" do
        assert_link "Reimbursements", exact: true, href: reimbursements_path
        shortcut = find_link("Campsite reservations", exact: true, href: my_campsites_path)
        assert_operator shortcut.native.rect.height, :>=, 44
        assert shortcut.evaluate_script("this.scrollWidth <= this.clientWidth && this.getBoundingClientRect().right <= innerWidth")
        shortcut.click
      end
      assert_current_path my_campsites_path
      assert_title "Campsite reservations", exact: true
      assert_selector ".profile-campsite-filters a[aria-current]", text: /All\s*1/
      find(".profile-campsite-filters a", text: /Reimbursed\s*0/).send_keys(:enter)
      assert_selector ".profile-campsite-filters a[aria-current]:focus", text: /Reimbursed\s*0/
      assert_selector phone_policy, visible: :all, count: 1
      assert_text "No campsites have been marked as reimbursed yet."
    end
  ensure
    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
  end

  test "a stale mobile page recognizes a new club payment and focuses the next outstanding campsite" do
    user = users(:sam)
    paid = campsites(:jtree_a)
    paid.update!(registered_by: user, registration_fee_cents: 9800)
    other = campsites(:yosemite_a)
    other.update!(registered_by: user, registration_fee_cents: 7500)
    log_in_as user
    page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: 360, height: 820,
      deviceScaleFactor: 1, mobile: true)
    visit my_campsites_path(campsite_filter: "not_reimbursed")
    assert_selector ".profile-campsite", count: 2
    assert_no_text "No payment recorded"
    assert_no_selector ".profile-campsite-club"
    assert_reservation_line(other.registration_number)
    admin = assign_role(users(:alex), :finance_admin)
    CampsiteReimbursementPayment.new(paid, admin).record_manual!(sender_id: admin.id, method: "other",
      date: "2026-01-02", notes: nil, reference: nil, version: paid.manual_reimbursement_version)
    find("#receipt_campsite_#{paid.id}").send_keys(:enter)
    save_receipt
    assert_selector "#receipt_campsite_#{other.id}:focus"
    assert_selector ".profile-campsite-filters a[aria-current]", text: /Not reimbursed\s*1/
    assert_empty user.campsite_acknowledgments
    find(".profile-campsite-filters a", text: /Reimbursed\s*1/).click
    assert_selector ".campsite-paid", text: /paid/i
    assert_no_selector ".profile-campsite form, .campsite-report-actions", visible: :all
    find(".campsite-details-trigger").click
    assert_selector "dialog[open] dd", text: admin.full_name
    click_button "Close"
    find(".profile-campsite-filters a", text: /All\s*2/).click
    assert_selector ".profile-campsite", count: 2
    assert_selector "#payment_campsite_#{paid.id} .campsite-paid"
    find("#receipt_campsite_#{other.id}").click
    save_receipt
    assert_selector ".profile-campsite-filters a[aria-current]", text: /All\s*2/
    assert_selector ".profile-campsite-filters a", text: /Reimbursed\s*2/
  ensure
    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
  end

  test "a long filtered history keeps the selected filter and moves back when its final page empties" do
    user = users(:sam)
    site = campsites(:jtree_a)
    site.update!(registered_by: user, registration_fee_cents: 6000)
    UserCampsiteHistory::PER_PAGE.times do |i|
      site.dup.update!(site_number: "Lake-#{i}", car_capacity: 0)
    end
    log_in_as user
    page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: 320, height: 700,
      deviceScaleFactor: 1, mobile: true)
    visit my_campsites_path
    header = find("h1")
    find(".profile-campsite-filters a", text: /Not reimbursed\s*11/).click
    assert_selector ".profile-campsite-filters a[aria-current]", text: /Not reimbursed\s*11/
    assert_selector ".profile-campsite", count: 10
    within(".profile-campsite-pages") { click_link "Next" }
    assert_selector ".profile-campsite", count: 1
    assert_text "2 of 2"
    assert_selector ".profile-campsite-filters a:focus", text: /Not reimbursed\s*11/
    assert page.evaluate_script("document.documentElement.scrollWidth <= innerWidth")
    find(".profile-campsite button").send_keys(:enter)
    save_receipt
    assert_selector ".profile-campsite-filters a[aria-current]", text: /Not reimbursed\s*10/
    assert_selector ".profile-campsite:last-child button:focus"
    assert_no_selector ".profile-campsite-pages"
    assert_equal header, find("h1")
    page.refresh
    assert_selector ".profile-campsite-filters a[aria-current]", text: /Not reimbursed\s*10/
    assert_selector ".profile-campsite", count: 10
  ensure
    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
  end

  test "personal reimbursement controls fit, keep keyboard focus and persist across visits" do
    user = users(:sam)
    site = campsites(:yosemite_a)
    site.update!(registered_by: user, registration_fee_cents: 8750)
    other = campsites(:jtree_a)
    other.campground.update!(name: "Hidden Valley Campground at Joshua Tree National Park")
    other.update!(registered_by: user, registration_fee_cents: 12500,
      registration_reimbursed_at: Date.new(2026, 11, 20), registration_reimbursement_method: "check",
      registration_reimbursed_by: users(:alex), registration_reimbursement_recorded_by: users(:alex))
    log_in_as user
    visit my_campsites_path(campsite_filter: "all")
    assert_title "Campsite reservations", exact: true
    assert_selector "h1", count: 1, text: "Campsite reservations"
    assert_selector "h1.page-title-with-icon svg[aria-hidden=true][focusable=false]"
    assert_selector ".profile-campsite", count: 2
    assert_text "11/20/26"
    assert_no_text "Club record"
    assert_selector ".profile-campsite-cost", text: "Reservation fee", count: 2
    assert_equal [ other, site ].map { |s| "payment_campsite_#{s.id}" }, all(".profile-campsite").map { |row| row[:id] }

    [ 1440, 820, 761, 760, 541, 540, 430, 390, 361, 360, 320 ].each do |width|
      page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: width, height: 900,
        deviceScaleFactor: 1, mobile: width <= 760)
      assert page.evaluate_script("document.documentElement.scrollWidth <= innerWidth"), "Page overflow at #{width}px"
      title = find("h1.page-title-with-icon span", exact_text: "Campsite reservations")
      assert_in_delta title.native.css_value("line-height").to_f, title.native.rect.height, 1, "Title wraps at #{width}px"
      assert find("h1").evaluate_script(<<~JS), "Title icon misaligned at #{width}px"
        (() => {
          const [icon, name] = [...this.children].map(child => child.getBoundingClientRect())
          return Math.abs(icon.y + icon.height / 2 - name.y - name.height / 2) < 2 &&
            Math.abs(icon.width - parseFloat(getComputedStyle(this).fontSize)) < 1
        })()
      JS
      all(".profile-campsite").each do |row|
        assert_site_line(row.find(".profile-campsite-site"), width)
        assert row.evaluate_script("this.scrollWidth <= this.clientWidth")
        assert_equal(width <= 760 ? %w[1px 1px 1px 1px] : %w[1px 0px 0px 0px],
          %w[top right bottom left].map { |side| row.native.css_value("border-#{side}-width") })
        assert_operator row.find("button").native.rect.height, :>=, 44 if row.has_selector?("button", wait: 0)
      end
      within "#payment_campsite_#{other.id}" do
        assert_equal 1, page.current_scope.text.scan("$125.00").size
        assert_selector ".campsite-paid", count: 1
        assert_selector "time", exact_text: "11/20/26", count: 1
        badge = find(".campsite-paid").native.rect
        date = find("time").native.rect
        assert_in_delta badge.y + badge.height / 2, date.y + date.height / 2, 2
        assert_operator date.x, :>, badge.x + badge.width
      end
      filters = find(".profile-campsite-filters")
      list = find(".profile-campsites")
      assert_in_delta list.native.rect.width, filters.native.rect.width, 1
      assert_in_delta list.native.rect.x, filters.native.rect.x, 1
      assert_equal "12px", list.native.css_value("row-gap") if width <= 760
      filters.all("a", count: 4).each do |link|
        assert_operator link.native.rect.height, :>=, 44
        button = link.find(".button")
        assert_in_delta(width <= 760 ? 36.96 : 44, button.native.rect.height, 0.5)
        assert_in_delta(width <= 760 ? 12.348 : 16, button.native.css_value("font-size").to_f, 0.01)
        assert_in_delta link.native.rect.width, button.native.rect.width, 1
        assert link.evaluate_script("this.scrollWidth <= this.clientWidth")
      end
    end
    find("#receipt_campsite_#{site.id}").send_keys(:enter)
    save_receipt
    assert_selector "#payment_campsite_#{site.id} .campsite-paid:focus"
    page.refresh
    assert_selector ".campsite-paid", count: 2
    assert_no_button "Edit reimbursement", visible: :all
    assert_selector ".campsite-report-actions > .campsite-receipt > button", text: "Mark as not reimbursed", count: 1
    visit my_campsites_path
    assert_selector ".profile-campsite-filters a[aria-current]", text: /All\s*2/
    assert_selector ".campsite-paid", count: 2
    find(".profile-campsite-filters a", text: /Not reimbursed\s*0/).click
    assert_selector ".profile-campsite-filters a[aria-current]", text: /Not reimbursed\s*0/
    assert_text "All your campsites are marked as reimbursed."
  ensure
    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
  end

  test "Reimbursed shows the selected reservation and automatic payment in a read-only dialog at all widths" do
    user = users(:sam)
    site = campsites(:yosemite_a)
    site.update!(registered_by: user, registration_fee_cents: 7500, registration_number: "YO-2026-A12")
    site.create_campsite_reimbursement!.attempts.create!(source: "paypal", recipient: user,
      initiated_by: @payer, initiator_name: @payer.full_name, status: "succeeded", method: "venmo",
      amount_cents: 7500, completed_at: Time.utc(2026, 6, 15, 1), trip_name: "Trip", site_label: "Site")
    other = campsites(:jtree_a)
    other.update!(registered_by: user, registration_number: "REG-" + "X" * 60, registration_fee_cents: 5000,
      registration_reimbursed_at: Date.new(2026, 11, 20), registration_reimbursement_method: "check",
      registration_reimbursed_by: users(:alex), registration_reimbursement_recorded_by: users(:alex))
    log_in_as user
    visit my_campsites_path(campsite_filter: "reimbursed")
    [ 390, 320, 760, 761, 1440 ].each do |width|
      page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: width, height: 650,
        deviceScaleFactor: 1, mobile: width <= 760)
      assert_selector ".campsite-paid", count: 2
      assert_selector "time[datetime='2026-06-14']", exact_text: "6/14/26"
      assert_no_selector ".campsite-number, .campsite-recorder"
      assert_no_text "Pat Climber"

      assert page.evaluate_script("document.documentElement.scrollWidth <= innerWidth")
      assert_selector ".campsite-details-trigger", count: 2
      [ site, other ].each do |reservation|
        trigger = "#payment_campsite_#{reservation.id} .campsite-details-trigger"
        link = find(trigger)
        assert_equal "400", link.native.css_value("font-weight")
        assert_equal "underline", link.native.css_value("text-decoration-line")
        assert_operator link.native.rect.height, :>=, 44
        edge = width <= 760 ? ".profile-campsite-cost" : ".profile-campsite-club"
        column = find("#payment_campsite_#{reservation.id} #{edge}").native.rect
        assert_in_delta column.x + column.width, link.native.rect.x + link.native.rect.width, 1
        if width <= 760
          dates = find("#payment_campsite_#{reservation.id} .profile-campsite-summary").native.rect
          badge = find("#payment_campsite_#{reservation.id} .campsite-paid").native.rect
          assert_includes 3..8, (badge.y - dates.y - dates.height).round
          assert_in_delta badge.y + badge.height / 2, link.native.rect.y + link.native.rect.height / 2, 1
        end
        find(trigger).click
        within "dialog[open]" do
          assert_text "Reimbursement details"
          assert_text reservation.registration_number
          assert_text reservation.campground.name
          assert_no_selector "form", visible: :all
          assert find(".confirmation-modal-content").evaluate_script("this.scrollWidth <= this.clientWidth")
          if reservation == site
            assert_reservation_line(site.registration_number)
            assert_text "Jun 14, 2026"
            assert_text "PayPal (automatic) · initiated by Pat Climber"
            assert_text "Cragmont via PayPal"
            assert_text "Venmo"
            page.send_keys :escape
          else
            assert_text "Check"
            assert_no_text "Pat Climber"
            click_button "Close"
          end
        end
        assert_selector "#{trigger}:focus"
      end
    end
  ensure
    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
  end

  test "Cancellations keeps Canceled and Paid visible with repayment and recorder in details at all widths" do
    user = users(:sam)
    site = campsites(:yosemite_a)
    site.update!(registered_by: user, registration_fee_cents: 7500, registration_number: "YO-2026-A12",
      registration_reimbursed_at: Date.new(2026, 4, 10), registration_reimbursement_method: "venmo",
      registration_reimbursed_by: @payer, registration_reimbursement_recorded_by: users(:alex))
    CampsiteCancellation.insert!({ campsite_id: site.id, holder_id: user.id, requested_by_id: @payer.id,
      confirmed_at: Time.utc(2026, 5, 1), paid_at: Time.utc(2026, 5, 3, 1), returned_cents: 6300,
      checkout_cents: 6300, stripe_session_id: "cs_test_returned", stripe_payment_intent_id: "pi_test_returned",
      estimated_cents: 6500, reimbursed_cents: 7500 })
    log_in_as user
    visit my_campsites_path(campsite_filter: "cancellations")
    [ 320, 390, 760, 761, 1440 ].each do |width|
      page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: width, height: 700,
        deviceScaleFactor: 1, mobile: width <= 760)
      assert_selector ".profile-campsite-reservation .status", text: /canceled/i
      assert_selector ".campsite-paid", text: /paid/i
      assert_no_selector ".campsite-task, .campsite-cancel-link"
      assert page.evaluate_script("document.documentElement.scrollWidth <= innerWidth")
      assert_no_selector ".campsite-recorder, .campsite-number, .campsite-cancellation-status"
      assert_text "4/10/26"

      trigger = find(".campsite-details-trigger", exact_text: "Show details")
      trigger.send_keys(:enter)
      within "dialog[open]" do
        assert_text "Cancellation details"
        assert_reservation_line(site.registration_number)
        assert_text "Repaid to Cragmont"
        assert_text "$63.00 · May 2, 2026"
        assert_text "Apr 10, 2026"
        assert_text "Recorded by"
        assert_text "Alex Rivera"
        assert_text "Paid by"
        assert_text "Pat Climber"
        assert_no_selector "form"
        assert find(".confirmation-modal-content").evaluate_script("this.scrollWidth <= this.clientWidth")
        width == 320 ? page.send_keys(:escape) : click_button("Close")
      end
      assert_selector ".campsite-details-trigger:focus"
    end
  ensure
    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
  end

  test "mobile cancellation details lead to the fee form and then the submitted request" do
    user = users(:sam)
    site = campsites(:yosemite_a)
    site.update!(registered_by: user, registration_fee_cents: 7500)
    cancellation = CampsiteCancellation.create!(campsite: site, holder: user, requested_by: @payer,
      confirmed_at: Time.current, estimated_cents: 0, reimbursed_cents: 0)
    log_in_as user
    page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: 320, height: 580,
      deviceScaleFactor: 1, mobile: true)
    visit my_campsites_path(campsite_filter: "cancellations")
    find(".campsite-details-trigger").click
    within "dialog[open]" do
      assert_text "enter the expense date and amount"
      click_link "Request cancellation fee"
    end
    assert_current_path new_reimbursement_path(request_type: "cancellation_fee", campsite_cancellation_id: cancellation.id)
    fill_in "reimbursement_request_fees_paid", with: "12.50"
    click_button "Submit request"
    assert_current_path reimbursements_path
    claim = cancellation.reload.fee_request
    visit my_campsites_path
    find(".campsite-details-trigger").click
    within "dialog[open]" do
      assert_text "You’ve already requested $12.50. Payment to you is pending."
      assert_no_link "Request cancellation fee"
      assert_link "Set up a reimbursement account", href: edit_profile_payout_destination_path
      assert find(".confirmation-modal-content").evaluate_script("this.scrollWidth <= this.clientWidth")
      link = find_link("View reimbursement request")
      assert_operator link.native.rect.height, :>=, 44
      link.send_keys(:enter)
    end
    assert_current_path reimbursement_path(claim)
    assert_selector "h1", text: "Reimbursement details"
    assert_equal 1, ReimbursementRequest.where(campsite_cancellation: cancellation).count
  ensure
    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
  end

  test "paid cancellation fees appear on the card and in details without a redundant repayment line" do
    user = users(:sam)
    site = campsites(:yosemite_a)
    site.update!(registered_by: user, registration_fee_cents: 7500)
    cancellation = CampsiteCancellation.create!(campsite: site, holder: user, requested_by: @payer,
      confirmed_at: Time.current, estimated_cents: 0, reimbursed_cents: 0)
    claim = user.reimbursement_requests.create!(request_type: :club_expense, campsite_cancellation: cancellation,
      expense_date: PacificTime.date(cancellation.confirmed_at), description: "Cancellation fee", fees_paid: "12.50", status: :paid)
    log_in_as user
    [ 320, 390, 1440 ].each do |width|
      page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: width, height: 680,
        deviceScaleFactor: 1, mobile: width <= 760)
      %w[all cancellations].each do |filter|
        visit my_campsites_path(campsite_filter: filter)
        assert_link "Cancellation fee paid: $12.50", href: reimbursement_path(claim)
        assert_selector ".profile-campsite-cost", text: "$75.00"
        assert_no_selector ".campsite-paid"
        assert page.evaluate_script("document.documentElement.scrollWidth <= innerWidth")
        assert_no_text(/no repayment due/i)

        find(".campsite-details-trigger").click
        within "dialog[open]" do
          assert_selector "dt", exact_text: "Cancellation fee paid to #{user.full_name}"
          assert find(".confirmation-modal-content").evaluate_script("this.scrollWidth <= this.clientWidth")
          assert_selector "dd", exact_text: "$12.50"
          assert_selector "dd", exact_text: "$75.00"
          assert_text(/no repayment due/i)
          click_button "Close"
        end
      end
    end
  ensure
    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
  end

  test "All adds an awaiting badge to unpaid cards while keeping the same details as each filter" do
    user = users(:sam)
    unpaid = campsites(:jtree_a)
    unpaid.update!(registered_by: user, registration_fee_cents: 5000, registration_number: "J-101")
    paid = campsites(:yosemite_a)
    paid.update!(registered_by: user, registration_fee_cents: 7500, registration_reimbursed_at: Date.new(2026, 4, 10),
      registration_reimbursement_method: "venmo", registration_reimbursed_by: @payer, registration_reimbursement_recorded_by: users(:alex))
    canceled = paid.dup
    canceled.update!(site_number: "B12", registration_number: "YO-2026-B12", car_capacity: 0)
    CampsiteCancellation.insert!({ campsite_id: canceled.id, holder_id: user.id, requested_by_id: @payer.id,
      confirmed_at: Time.utc(2026, 5, 1), paid_at: Time.utc(2026, 5, 3, 1), returned_cents: 6300,
      checkout_cents: 6300, stripe_session_id: "cs_test_mixed", stripe_payment_intent_id: "pi_test_mixed",
      estimated_cents: 6500, reimbursed_cents: 7500 })
    log_in_as user
    [ 320, 390, 761, 1440 ].each do |width|
      page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: width, height: 800,
        deviceScaleFactor: 1, mobile: width <= 760)
      visit my_campsites_path
      assert_selector ".profile-campsite", count: 3
      assert_no_text "No payment recorded"
      assert_selector ".campsite-details-trigger", count: 2
      badge = find(".campsite-awaiting", text: /awaiting\s+reimbursement/i)
      assert_equal "rgba(255, 248, 219, 1)", badge.native.css_value("background-color")
      assert badge.evaluate_script("this.scrollWidth <= this.clientWidth")
      assert page.evaluate_script("document.documentElement.scrollWidth <= innerWidth")
      assert_selector "#payment_campsite_#{unpaid.id} .campsite-awaiting"
      cards = { "not_reimbursed" => unpaid, "reimbursed" => paid, "cancellations" => canceled }
      snapshots = cards.transform_values { |site| card_snapshot(site) }
      cards.each do |filter, site|
        find(".profile-campsite-filters a[href*='campsite_filter=#{filter}']").click
        assert_selector ".profile-campsite", count: 1
        assert_no_selector ".campsite-awaiting", visible: :all
        assert_equal snapshots.fetch(filter), card_snapshot(site), "#{filter} at #{width}px"
      end
    end
  ensure
    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
  end

  private

  def card_snapshot(site)
    row = find("#payment_campsite_#{site.id}")
    text = row.text.sub(/awaiting\s+reimbursement/i, "").squish
    if row.has_selector?(".campsite-details-trigger", wait: 0)
      row.find(".campsite-details-trigger").click
      details = row.find("dialog[open]").text
      row.find("dialog[open] button", exact_text: "Close").click
      assert_no_selector "dialog[open]"
    end
    [ text, details ]
  end

  def assert_reservation_line(value)
    line = find(".campsite-number", text: value)
    assert_selector ".campsite-number span[aria-hidden='true']", text: "Reservation #"
    link = line.find("a[target='_blank'][href='#{CampsiteCancellation::RESERVATIONS_URL}']", exact_text: value)
    assert_equal "400", link.native.css_value("font-weight")
    assert_equal "underline", link.native.css_value("text-decoration-line")
    assert_in_delta line.native.css_value("line-height").to_f, line.native.rect.height, 1
    assert line.evaluate_script("this.scrollWidth <= this.clientWidth")
  end

  def assert_report_details(user, note, payer, method, amount: "$10.50")
    assert_no_selector ".campsite-recorder, .campsite-personal-note"
    assert_no_text note

    find(".campsite-details-trigger", exact_text: "Show details").send_keys(:enter)
    within "dialog[open]" do
      assert_selector "dt", exact_text: "Paid by"
      [ user.full_name, note, payer, method, amount ].each { |text| assert_selector "dd", exact_text: text }
      assert_selector "button:focus", text: "Close"
      click_button "Close"
    end
    assert_selector ".campsite-details-trigger:focus"
  end

  def assert_site_line(label, width)
    assert_equal(width <= 760 ? "block" : "inline", label.native.css_value("display"))
    assert_equal(width <= 760 ? "400" : "600", label.native.css_value("font-weight"))
    assert_equal "600", label.find(:xpath, "..").native.css_value("font-weight")
    return if width > 760

    assert_operator label.native.rect.y, :>, label.find(:xpath, "..").native.rect.y
    assert_in_delta label.native.css_value("line-height").to_f, label.native.rect.height, 1, "#{label.text} at #{width}px"
  end

  def save_receipt
    within "dialog[open]" do
      select "Pat Climber", from: "Who paid you?"
      select "PayPal", from: "Payment method"
      click_button "Mark as reimbursed"
    end
  end
end

require "application_system_test_case"

class CampsiteRefundReturnTest < ApplicationSystemTestCase
  setup do
    trip = trips(:yosemite)
    start = PacificTime.date(Time.current) + 14
    trip.update!(start_date: start, end_date: start + 3)
    trip.campsites.each { |site| site.update!(arrival_date: trip.start_date, checkout_date: trip.end_date) }
  end

  test "Site Admin uses the Trips menu and requests two sites without visiting Finance" do
    admin = assign_role(users(:sam), :super_admin)
    trip = trips(:yosemite)
    campsites(:yosemite_b).update!(registered_by: users(:alex))
    log_in_as(admin)
    visit admin_trip_path(trip)
    assert_link "Campsite cancellations", href: admin_campsite_cancellations_path(trip_id: trip.id)
    check_widths do |width|
      mobile = width <= 980
      find("#admin-nav-toggle", visible: :all).send_keys(:space) if mobile
      assert_no_selector ".admin-nav summary", text: "Finances"
      find(".admin-nav summary", text: "Trips").send_keys(:enter)
      assert_equal [ "Trips", "Trip Reports", "Campsite Review", "Cancellations" ], all(".admin-nav details[open] a").map(&:text)
      find_link("Cancellations", exact: true).send_keys(:escape)
      assert_selector ".admin-nav summary:focus", text: "Trips"
      if mobile
        find(".admin-nav summary:focus").send_keys(:escape)
        assert_no_selector ".admin-nav"
        assert_selector "#admin-nav-toggle:focus", visible: :all
      end
    end
    find(".admin-nav-toggle").click
    find(".admin-nav summary", text: "Trips").click
    click_link "Cancellations", exact: true
    assert_current_path admin_campsite_cancellations_path
    assert_no_link "Campsite Reimbursements"
    choose_trip(trip)
    2.times do |index|
      first(".cancellation-site input[type=radio]:enabled").click
      click_button "Start cancellation request"
      within "dialog[open]" do
        assert_selector "li", count: 1
        assert_no_text "Reimbursed amount:"
        assert_no_text "The email will also include a link to repay the refunded amount."
        assert_text "This campsite will close to new participant signups immediately."
        click_button "Request cancellation"
      end
      assert_text "Outstanding (#{index + 1})"
    end
    assert_text "Outstanding (2)"
    assert_equal 2, CampsiteCancellation.where(requested_by: admin).count
    check_widths do
      assert_button "Show details", count: 2
      assert_no_button "Resend link"
      assert_no_selector ".cancellation-details", text: "Reimbursed to reservation holder", visible: :all
      assert_no_selector ".cancellation-table td[data-label=Variance]"
      assert_no_selector ".cancellation-details", text: "Variance from estimate:", visible: :all
    end
  ensure
    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
  end

  test "changing Trip refreshes choices and both lists, clears selections and never sends requests" do
    admin = assign_role(users(:sam), :super_admin)
    trip = trips(:yosemite)
    second = trips(:jtree)
    campgrounds(:hidden_valley).update!(recreation_gov: true)
    second.update!(name: "Yosemite Winter", start_date: trip.start_date + 7, end_date: trip.end_date + 7)
    first_site = campsites(:yosemite_a)
    other_site = campsites(:jtree_a)
    other_site.update!(registered_by: users(:alex), arrival_date: second.start_date, checkout_date: second.end_date)
    campsites(:yosemite_b).update!(registered_by: users(:alex))
    [ first_site, other_site ].each do |site|
      record = CampsiteCancellation.request!(site.trip, [ site.id.to_s ], admin, versions: { site.id.to_s => site.cancellation_version })
      CampsiteRepayment.new(record).confirm! if site == other_site
    end

    log_in_as(admin)
    visit admin_campsite_cancellations_path
    assert_no_select "Trip"
    assert_no_button "Show sites"
    assert_no_selector ".cancellation-request"
    assert_text "Outstanding (1)"
    assert_text "Settled (1)"
    assert_no_difference "CampsiteCancellation.count" do
      find_button("Select a specific trip").send_keys(:enter)
      assert_select "Trip", selected: "Choose a trip"
      field = find_field("Trip")
      field.send_keys(trip.name.first)
      assert_selector ".cancellation-request", text: trip.name
      assert_selector "select#trip_id:focus"
      assert_text "Outstanding (1)"
      assert_text "Settled (0)"
      assert_current_path(/trip_id=#{trip.id}/)
      assert_link trip.name, href: admin_trip_path(trip)
      find(".cancellation-site input[type=radio]:enabled").click
      assert_selector ".cancellation-site input:checked", count: 1
      select trip_label(second), from: "Trip"
      assert_selector ".cancellation-request", text: second.name
      assert_no_selector ".cancellation-site input:checked"
      assert_text "Outstanding (0)"
      assert_text "Settled (1)"
      assert_button "Start cancellation request", disabled: true

      field.send_keys(trip.name.first)
      assert_selector ".cancellation-request", text: trip.name
      assert_no_selector ".cancellation-site input:checked"
      find(".cancellation-site input[type=radio]:enabled").click
      find_button("Outstanding and Settled Cancellations").send_keys(:enter)
      assert_no_selector ".cancellation-request"
      assert_no_select "Trip"
      assert_text "Outstanding (1)"
      assert_text "Settled (1)"
      assert_no_selector "dialog[open]"
      click_button "Select a specific trip"
      field = find_field("Trip")
      # Repeated initials cycle through matching options without a typeahead timeout.
      field.send_keys(trip.name.first, second.name.first)
      assert_selector ".cancellation-request", text: second.name
      field.send_keys(trip.name.first)
      assert_selector ".cancellation-request", text: trip.name
      assert_no_selector ".cancellation-site input:checked"
      assert_button "Start cancellation request", disabled: true
    end
  end

  test "finance chooses sites, reviews with the keyboard and sees the holder's report" do
    admin = assign_role(users(:sam), :finance_admin)
    site = campsites(:yosemite_a)
    site.update!(registration_fee_cents: 8425, registration_reimbursed_at: 2.months.ago,
      registration_reimbursed_by: admin, registration_reimbursement_method: "check",
      registration_reimbursement_recorded_by: admin)
    campsites(:yosemite_b).update!(registered_by: users(:alex))
    site.campground.update!(name: "Upper Pines Campground near the Yosemite Valley Trailhead")
    log_in_as(admin)
    visit admin_campsite_reimbursements_path
    check_widths { assert_link "Cancellations & repayments" }
    click_link "Cancellations & repayments"
    choose_trip(site.trip)
    assert_button "Start cancellation request", disabled: true
    assert_no_button "Select all eligible sites"
    assert_no_selector ".cancellation-site input:checked"
    find("#cancel-site-#{campsites(:yosemite_b).id}").send_keys(:space)
    find("#cancel-site-#{site.id}").send_keys(:space)
    assert_selector ".cancellation-site input:checked", count: 1
    check_widths do
      find_button("Start cancellation request").send_keys(:enter)
      within "dialog[open]" do
        assert_selector "li", text: "A12", count: 1
        assert_no_text "A13"
        assert_text "Reservation holder: Alex Rivera"
        assert_no_text "Check the sites"
        assert_text "This will email the reservation holder and ask them to cancel the campsite on Recreation.gov."
        assert_text "The email will also include a link to repay the refunded amount."
        assert_selector "#request-instructions p:last-child", text: "This campsite will close to new participant signups immediately."
        assert_selector ".cancellation-review-heading strong", text: "#{site.campground.name}:"
        assert_selector "li div:nth-child(2)", text: "Arrival: #{site.arrival_date.strftime('%m/%d/%y')} · Checkout: #{site.checkout_date.strftime('%m/%d/%y')}"
        assert_selector "li div:nth-child(3) strong", text: "Reservation holder:"
        assert_selector "li div:nth-child(4)", text: "Reimbursed amount: $84.25"
        assert_selector "li div:nth-child(5)", text: "Estimated refund: $74.25"
        assert_selector "li div:nth-child(6)", exact_text: "No participants signed up for this campsite."
        assert_selector "button:focus", text: "Cancel"
        assert find(".confirmation-modal-content").evaluate_script("this.scrollWidth <= this.clientWidth")
        find_button("Cancel", exact: true).send_keys(:escape)
      end
      assert_no_selector "dialog[open]"
      assert_selector "button:focus", text: "Start cancellation request"
    end
    click_button "Start cancellation request"
    click_button "Request cancellation"
    assert_text "Outstanding (1)"
    check_widths { assert_button "Show details" }
    assert_no_button "Resend link"
    click_button "Show details"
    within "dialog[open]" do
      assert_button "Resend link"
      assert_text "Reimbursed to reservation holder: $84.25"
      assert_text "Returned from reservation holder to Cragmont: —"
      click_button "Close"
    end
    assert_not campsites(:yosemite_b).reload.cancellation_requested?
    record = site.reload.campsite_cancellation
    visit campsite_cancellation_path(token: record.generate_token_for(:holder))
    assert_button "I’ve canceled and I’m waiting for the refund"
    click_button "I’ve canceled and I’m waiting for the refund"
    assert_selector "dialog[open] button:focus", text: "Cancel"
    page.send_keys(:escape)
    assert_no_selector "dialog[open]"
    assert_nil record.reload.confirmed_at
    assert_no_field "amount"
    find("summary", text: "I’ve canceled and I’ve received the refund").click
    check_widths do
      assert_field "amount", with: "74.25"
      assert_selector "label[for=amount] .required-marker"
      assert_button "Continue to card payment"
    end
    fill_in "amount", with: "73.29"
    find_field("amount").send_keys(:tab)
    assert_selector "button:focus", text: "Continue to card payment"
    within ".refund-payment form" do
      assert_selector "button[type=submit]", text: "Continue to card payment"
      assert_no_selector "dialog", visible: :all
    end
    assert_nil record.reload.confirmed_at
    click_button "I canceled and no refund is due"
    within "dialog[open]" do
      assert_text "A12"
      click_button "Confirm no refund"
    end
    assert_text "Thanks for reporting"
    visit admin_campsite_cancellations_path
    assert_text /No refund · needs review/i
    assert_no_selector ".cancellation-table th", text: /Refund estimate/i
    click_button "Show details"
    within "dialog[open]" do
      assert_text "Cancellation requested"
      assert_text "Cancellation confirmed"
      assert_text "No refund reported"
      assert_text "Refund estimate: $74.25"
      assert_text "Variance from estimate:"
      assert_selector "button:focus", text: "Close"
    end
    page.send_keys(:escape)
    assert_no_selector "dialog[open]"
    click_button "Review", exact: true
    within "dialog[open]" do
      assert_text "A12"
      click_button "Accept no refund"
    end
    assert_text "Settled (1)"
    assert_text /No refund · reviewed/i
    click_button "Show details"
    within "dialog[open]" do
      assert_text "No refund reviewed"
      click_button "Close"
    end
  ensure
    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
  end

  test "occupied sites stay visible and explain the disabled checkbox without allowing selection" do
    admin = assign_role(users(:sam), :finance_admin)
    site = campsites(:yosemite_a)
    site.update!(registration_fee_cents: 8425, registration_reimbursed_at: 1.month.ago,
      registration_reimbursed_by: admin, registration_reimbursement_method: "check",
      registration_reimbursement_recorded_by: admin)
    create_campsite_signup!(campsite: site, user: users(:alex))
    log_in_as(admin)
    visit admin_campsite_cancellations_path(trip_id: site.trip_id)
    assert_selector ".cancellation-site", text: /\$84.25 Reimbursed · 1 participant/
    assert_selector "#cancel-site-#{site.id}[disabled]"
    assert_button "Start cancellation request", disabled: true
    assert_no_button "Select all eligible sites"
    trigger = find(".occupied-site button[aria-describedby]")
    tip = "#occupied-site-#{site.id}"
    assert_no_selector tip
    trigger.hover
    assert_selector tip, text: "Move all participants to another campsite before requesting cancellation."
    trigger.send_keys(:escape)
    assert_no_selector tip
    find("h2.page-title-with-icon").click
    trigger.send_keys(:space)
    assert_selector tip
    trigger.send_keys(:escape)
    assert_no_selector tip
    check_widths do
      trigger.click
      assert_selector tip
      assert find(tip).evaluate_script("this.getBoundingClientRect().left >= 0 && this.getBoundingClientRect().right <= innerWidth")
      trigger.send_keys(:escape)
    end
  ensure
    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
  end

  private

  def trip_label(trip)
    "#{trip.name} · #{trip.start_date.strftime('%m/%d/%y')} – #{trip.end_date.strftime('%m/%d/%y')}"
  end

  def choose_trip(trip)
    click_button "Select a specific trip"
    select trip_label(trip), from: "Trip"
  end

  def check_widths
    [ 1440, 1024, 760, 360, 320 ].each do |width|
      page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: width, height: 860, deviceScaleFactor: 1, mobile: false)
      yield width
      assert page.evaluate_script("document.documentElement.scrollWidth <= innerWidth"), "Overflow at #{width}px"
      assert page.evaluate_script("Array.from(document.querySelectorAll('.cancellation-panel .table-wrapper')).every(el => el.scrollWidth <= el.clientWidth)"), "Table overflow at #{width}px"
    end
  end
end

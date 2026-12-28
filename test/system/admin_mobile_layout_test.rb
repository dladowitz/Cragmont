require "application_system_test_case"

class AdminMobileLayoutTest < ApplicationSystemTestCase
  setup do
    users(:alex).roles = [ roles(:platform_admin) ]
    campsites(:yosemite_a).update!(registration_fee: "84.25")
    campsites(:yosemite_b).update!(registration_fee: "0")
    visit new_session_path
    fill_in "Email", with: users(:alex).email
    fill_in "Password", with: "password"
    click_button "Log in", exact: true
    assert_selector ".account-nav"
  end

  teardown do
    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
  end

  test "membership badges sit beside the name on both profile pages" do
    [ [ profile_path, "Member" ], [ admin_user_path(users(:sam)), "Non-member" ] ].each do |path, label|
      visit path
      badge = find(".profile-name .status", text: /\A#{label}\z/i)
      name = find(".profile-name :is(h1, h2)")
      [ 320, 360, 760, 980, 981, 1440 ].each do |width|
        page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: width, height: 900, deviceScaleFactor: 1, mobile: false)
        assert page.evaluate_script("document.documentElement.scrollWidth <= innerWidth"), "#{path} at #{width}px"
        save_screenshot(Rails.root.join("tmp/screenshots/profile-#{label}-#{width}.png"))
        expected_size = path == profile_path && width > 980 ? 1.0 : 0.72
        size = badge.evaluate_script("parseFloat(getComputedStyle(this).fontSize) / parseFloat(getComputedStyle(document.documentElement).fontSize)")
        assert_in_delta expected_size, size, 0.01
        assert_operator badge.native.rect.x, :>, name.native.rect.x + name.native.rect.width
        assert_in_delta name.native.rect.y + name.native.rect.height / 2, badge.native.rect.y + badge.native.rect.height / 2, 2
      end
    end
  end

  test "new camping trip end-date picker starts on the selected start date" do
    visit new_admin_trip_path(trip_type: "camping")

    start_date = Date.current.next_month.beginning_of_month
    later_end_date = start_date.next_month
    page.execute_script("arguments[0].value = arguments[1]", find_field("Start date"), start_date.iso8601)
    assert_field "End date", with: ""

    find_field("End date").click
    assert_field "End date", with: start_date.iso8601
    find_field("End date").send_keys(:escape, :tab)

    page.execute_script("arguments[0].value = arguments[1]", find_field("End date"), later_end_date.iso8601)
    find_field("End date").click
    assert_field "End date", with: later_end_date.iso8601
  end

  test "admin records and navigation reflow without horizontal scrolling on small screens" do
    help_request = HelpRequest.create!(user: users(:sam), reason: "trip_help", subject: "Arriving late for the Yosemite climbing weekend",
      name: "Sam Lee", email: "a-long-participant-address@example.com", message: "Where should I meet the group?")
    campgrounds(:upper_pines).update!(name: "Hodgdon Meadow Campground")
    resources = { "WhatsApp Group" => "https://chat.whatsapp.com/test", "Weather" => "https://forecast.weather.gov/test", "Mountain Project" => "https://www.mountainproject.com/area/test", "Guide Book" => "https://example.com/a-long-guide-book-address", "Google Photo Album" => "https://photos.app.goo.gl/test" }
    trips(:yosemite).update!(name: "Yosemite Valley and Tuolumne Meadows Climbing Weekend",
      whatsapp_group: resources["WhatsApp Group"], weather_url: resources["Weather"], mountain_project_url: resources["Mountain Project"],
      guide_book_url: resources["Guide Book"], photo_album_url: resources["Google Photo Album"], sun_exposure: "Afternoon shade")
    {
      "trips" => admin_trips_path,
      "reimbursements" => admin_campsite_reimbursements_path(filters: "1", reimbursement_status: [ "all" ]),
      "help" => admin_help_requests_path,
      "campgrounds" => admin_campgrounds_path,
      "assigned-campsites" => admin_campground_path(campgrounds(:upper_pines)),
      "manage" => admin_trip_path(trips(:yosemite))
    }.each do |name, path|
      visit path
      [ [ 1440, 1000 ], [ 981, 900 ], [ 980, 900 ], [ 768, 1024 ], [ 760, 1024 ], [ 717, 512 ], [ 390, 844 ], [ 344, 882 ] ].each do |width, height|
        page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: width, height: height, deviceScaleFactor: 1, mobile: false)
        assert_operator page.evaluate_script("document.documentElement.scrollWidth - innerWidth"), :<=, 0, "#{name} at #{width}px"
        if name == "manage"
          within ".admin-trip-resources-panel" do
            assert_text "Afternoon shade"
            resources.each do |label, url|
              link = find("a[href='#{url}']")
              assert_equal(width <= 760 ? label : url, link.text)
              assert_equal url, link[:href]
              assert_equal "_blank", link[:target]
              assert_equal "noopener", link[:rel]
              if width <= 760
                assert_no_text url
                assert_equal "underline", link.native.css_value("text-decoration-line")
                assert_operator link.native.rect.height, :>=, 44
              end
            end
          end
          find(".admin-trip-resources-panel").evaluate_script("this.scrollIntoView({block: 'start', behavior: 'instant'})")
          save_screenshot(Rails.root.join("tmp/screenshots/admin-resources-#{width}.png"))
          links = all(".trip-management-actions > a", count: 6)
          header = find(".trip-management-header").native.rect
          heading = find(".trip-management-header h2").native.rect
          reimbursement = find(".trip-management-header .trip-reimbursement-summary").native.rect
          assert_operator heading.x + heading.width, :<, reimbursement.x
          assert_operator reimbursement.y, :<, heading.y + heading.height
          assert_in_delta header.x + header.width, reimbursement.x + reimbursement.width, 1
          if width <= 980
            assert_equal 1, links.map { |link| link.native.rect.x }.uniq.size
            assert_equal 1, links.map { |link| link.native.rect.width }.uniq.size
            assert_in_delta find(".trip-management-content").native.rect.width, links.first.native.rect.width, 1
            links.each { |link| assert_operator link.native.rect.height, :>=, 48 }
            assert_equal "0px", links.last.native.css_value("border-bottom-width")
          else
            assert_equal 1, links.map { |link| link.native.rect.y }.uniq.size
            links.each do |link|
              assert_operator link.evaluate_script("this.scrollWidth - this.clientWidth"), :<=, 1, "#{link.text} at #{width}px"
            end
          end
          find(".trip-management-panel").evaluate_script("this.scrollIntoView({block: 'start', behavior: 'instant'})")
        else
          all(".admin-record-table").each do |table|
            assert_equal(width <= 980 ? "grid" : "table-row", table.first("tbody > tr").native.css_value("display"))
            next if width > 980

            assert_operator table.evaluate_script("this.scrollWidth - this.clientWidth"), :<=, 1
            assert_equal "none", table.evaluate_script("getComputedStyle(this, '::before').display")
            table.all(":scope > tbody > tr > td").each do |cell|
              assert_operator cell.evaluate_script("this.scrollWidth - this.clientWidth"), :<=, 1, "Clipped #{cell.text} at #{width}px"
            end
            if name == "trips"
              table.all(":scope > tbody > tr > td:nth-child(n + 2):nth-child(-n + 5)").each do |cell|
                assert_equal "right", cell.native.css_value("text-align")
                assert_equal "left", cell.evaluate_script("getComputedStyle(this, '::before').textAlign")
                cell.all(":scope > .status, :scope > .date-pair").each do |value|
                  assert_in_delta cell.native.rect.x + cell.native.rect.width, value.native.rect.x + value.native.rect.width, 1
                end
              end
            end
            if name == "help"
              row = table.first("tbody > tr")
              assert_operator row.find(".table-actions").native.rect.y, :>, row.find("td[data-label='Received']").native.rect.y
            end
          end
          first(".admin-record-table").evaluate_script("this.scrollIntoView({block: 'start', behavior: 'instant'})")
        end
        save_screenshot(Rails.root.join("tmp/screenshots/admin-mobile-#{name}-#{width}.png"))
      end
    end
    visit admin_trip_path(trips(:yosemite))
    find(".trip-management-actions a", text: "Trip Readiness").click
    assert_current_path readiness_admin_trip_path(trips(:yosemite))
    visit admin_help_requests_path
    find(".trip-filter-disclosure > summary").send_keys(:return)
    find_field("Replied").send_keys(:space)
    find_field("Resolved").send_keys(:space)
    find_button("Apply", exact: true).send_keys(:return)
    assert_selector ".trip-filter-disclosure:not([open]) > summary", text: "Filters: Open", exact_text: true
    click_link "View", exact: true
    assert_current_path admin_help_request_path(help_request)
    visit admin_campgrounds_path
    click_link "Hodgdon Meadow Campground", exact: true
    assert_current_path admin_campground_path(campgrounds(:upper_pines))
    find(".admin-record-table").find_link(trips(:yosemite).name, match: :first).click
    assert_current_path admin_trip_path(trips(:yosemite))
  end

  test "trip chooser opens over the filtered list and only navigates after a type is chosen" do
    visit admin_trips_path(filters: 1, status: [ "published" ])
    assert_no_difference "Trip.count" do
      [ 1440, 760, 360, 320 ].each do |width|
        page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: width, height: 800, deviceScaleFactor: 1, mobile: false)
        assert_selector ".admin-trips-heading h2 svg", count: 4
        assert_selector ".admin-trips-table .trip-type-badge svg[data-trip-type=camping]"
        assert_no_selector ".admin-record-title svg"
        url = current_url
        find_button("New trip", exact: true).send_keys(:enter)
        assert_selector "dialog[open] .trip-type-choice-actions a svg", count: 4
        assert_selector "dialog[open] a:focus", text: "Camping trip"
        assert find("dialog[open]").evaluate_script("this.scrollWidth <= this.clientWidth")
        find_link("Camping trip").send_keys(:escape)
        assert_selector "button:focus", text: "New trip"
        click_button "New trip", exact: true
        click_button "Cancel", exact: true
        assert_no_selector "dialog[open]"
        assert_current_path url, url: true
        assert_checked_field "Published"
        assert_unchecked_field "Draft"
      end
      visit new_admin_trip_path
      assert_selector "dialog[open] .trip-type-choice-actions"
      click_link "Day trip", exact: true
      assert_current_path new_admin_trip_path(trip_type: "day_trip")
      assert_selector "h2 svg[data-trip-type=day_trip]"
      assert_field "Trip name"
    end
  end

  test "mobile filters stay understandable and reimbursement can be completed from a record" do
    assign_role(users(:sam), :trip_admin)
    page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: 390, height: 844, deviceScaleFactor: 1, mobile: false)
    visit admin_trips_path
    assert_no_selector ".trip-filter-disclosure"
    assert_selector ".admin-trips-filters input[type=checkbox]", count: 4
    assert_checked_field "Draft"
    assert_checked_field "Published"
    find_field("Draft").send_keys(:space)
    find_field("Archived").send_keys(:space)
    assert_checked_field "Archived"
    assert_no_button "Apply filters"
    assert_current_path(/status(?:%5B%5D|\[\])=archived/i)
    assert_selector "#trip_status_archived:focus"
    assert_no_selector ".admin-record-table", text: trips(:jtree).name
    assert_checked_field "Published"
    assert_checked_field "Archived"
    assert_unchecked_field "Draft"
    save_screenshot(Rails.root.join("tmp/screenshots/admin-mobile-filters.png"))
    uncheck "Published"
    uncheck "Archived"
    assert_selector "#trip-results", text: "No trips found."
    assert_no_selector ".admin-trips-filters input:checked"
    check "Published"
    assert_link trips(:yosemite).name, href: admin_trip_path(trips(:yosemite))

    visit admin_campsite_reimbursements_path
    assert_selector :select, "View Reimbursements", selected: "Unreimbursed"
    select_field = find_field("View Reimbursements")
    assert_equal "48px", select_field.native.css_value("padding-right")
    assert_equal "calc(100% - 24px) 50%, calc(100% - 17px) 50%", select_field.native.css_value("background-position")
    save_screenshot(Rails.root.join("tmp/screenshots/admin-mobile-reimbursement-filter.png"))
    select "All reimbursements", from: "View Reimbursements"
    assert_current_path(/reimbursement_status(?:%5B%5D|\[\])=all/i)
    assert_selector "#campsite-reimbursement-#{campsites(:yosemite_b).id}"
    find("#campsite-reimbursement-#{campsites(:yosemite_a).id}").click_button("Record manual reimbursement")
    within "dialog[open]" do
      assert_selector "h2", exact_text: "Record manual reimbursement"
      assert_selector "dt", exact_text: "Reserved by"
      assert_text "Record a payment already made outside Cragmont. No money will be sent."
      assert_equal [ "Reserved by", "Campsite", "Dates", "Amount", "Recorded by" ], all("dt").map(&:text)
      assert_text "#{users(:alex).full_name} (you)"
      assert_selector "time", count: 2
      assert_operator page.evaluate_script("document.documentElement.scrollWidth - innerWidth"), :<=, 0
      [ 344, 390, 1440 ].each do |width|
        page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: width, height: 900, deviceScaleFactor: 1, mobile: false)
        assert find(".signup-modal-content").evaluate_script("this.scrollWidth <= this.clientWidth")
        assert_no_selector ".reimbursement-copy-icon, .wallet-payment-action"
        all("label .required-marker", count: 3).each do |marker|
          assert_equal "inline", marker.native.css_value("display")
        end
      end
      page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: 390, height: 844, deviceScaleFactor: 1, mobile: false)
      select "#{users(:sam).full_name} (Trip Admin)", from: "Reimbursed by"
      select "Venmo", from: "Reimbursement method"
      fill_in "Date of reimbursement", with: Date.new(2026, 9, 27)
      find_field("Date of reimbursement").send_keys(:escape, :tab)
      click_button "Record Reimbursement"
    end
    assert_no_selector "dialog[open]"
    assert_selector :select, "View Reimbursements", selected: "All reimbursements"
    assert_selector "#campsite-reimbursement-#{campsites(:yosemite_a).id} td[data-label='Status'] time", text: "9/27/26"
    within "#campsite-reimbursement-#{campsites(:yosemite_a).id} td[data-label='Actions']" do
      assert_button "Reimbursed - Manually Sent", exact: true
      assert_selector "span.muted", exact_text: "· Venmo"
    end
    assert_equal users(:sam), campsites(:yosemite_a).reload.reimbursement_attempt.manual_sender
    select "Reimbursed", from: "View Reimbursements"
    # This record also exists on the old page. Wait for the submitted filter's
    # navigation before asking Chrome about nodes in the replacement document.
    assert_current_path(/reimbursement_status(?:%5B%5D|\[\])=reimbursed/i)
    assert_selector "#campsite-reimbursement-#{campsites(:yosemite_a).id}"
    assert_no_selector "#campsite-reimbursement-#{campsites(:yosemite_b).id}"
    within "#campsite-reimbursement-#{campsites(:yosemite_a).id}" do
      assert_no_link "Reimbursement history"
      click_button "Reimbursed - Manually Sent", exact: true
    end
    within "dialog[open]" do
      assert_text "Venmo - Manually Sent"
      assert_selector "turbo-frame h3", text: "Payout details"
      click_button "Close", exact: true
    end
    assert_current_path(/reimbursement_status(?:%5B%5D|\[\])=reimbursed/i)
    assert_selector :select, "View Reimbursements", selected: "Reimbursed"
  end

  test "trip details email template preview fits a phone viewport" do
    TripDetailsEmailTemplate.ensure_defaults!
    template = TripDetailsEmailTemplate.find_by!(area_key: "yosemite", name: "Yosemite")
    visit edit_admin_trip_details_email_template_path(template)

    [ 320, 390 ].each do |width|
      page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: width, height: 844, deviceScaleFactor: 1, mobile: false)
      assert_operator page.evaluate_script("document.documentElement.scrollWidth - innerWidth"), :<=, 0, "Page at #{width}px"
      preview = find(".trip-details-email-preview-panel")
      assert_operator preview.evaluate_script("this.scrollWidth - this.clientWidth"), :<=, 1, "Preview at #{width}px"
    end
  end

  test "campsite URL sits under reservation cost and stacks below reservation number on phones" do
    trip = trips(:yosemite)
    [ new_admin_trip_campsite_path(trip), edit_admin_trip_campsite_path(trip, campsites(:yosemite_a)) ].each do |path|
      visit path
      fill_in "Campsite URL", with: "https://example.org/sites/#{"long-path" * 30}"
      [ 360, 760, 884, 1440 ].each do |width|
        page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: width, height: 900, deviceScaleFactor: 1, mobile: width <= 760)
        cost = find("label[for='campsite_registration_fee']").native.rect
        number = find("label[for='campsite_registration_number']").native.rect
        url = find("label[for='campsite_campsite_url']").native.rect
        assert_in_delta cost.x, url.x, 1
        assert_operator url.y, :>, cost.y
        assert_operator find_field("Notes").native.rect.y, :>, url.y
        assert_in_delta find("#campsite_registration_number").native.rect.width, find_field("Campsite URL").native.rect.width, 1
        if width <= 760
          assert_operator url.y, :>, number.y
        else
          assert_in_delta number.y, url.y, 1
          assert_operator url.x, :>, number.x
        end
        assert page.evaluate_script("document.documentElement.scrollWidth <= innerWidth")
      end
    end
  end

  test "form footers align on phones and album settings keep their checkbox beside the label" do
    create_campsite_signup!(campsite: campsites(:yosemite_a), user: users(:sam))
    [ edit_admin_trip_campsite_path(trips(:yosemite), campsites(:yosemite_a)),
      edit_admin_trip_path(trips(:yosemite)), edit_admin_user_path(users(:sam)), new_admin_trip_report_path ].each do |path|
      [ 344, 390, 768, 1440 ].each do |width|
        page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: width, height: 900, deviceScaleFactor: 1, mobile: false)
        visit path
        assert_operator page.evaluate_script("document.documentElement.scrollWidth - innerWidth"), :<=, 0
        if width <= 760
          actions = find(".panel > .admin-form > .form-actions")
          buttons = actions.all(":scope > .button, :scope > input[type='submit']", count: 2)
          assert_in_delta buttons.first.native.rect.width, buttons.last.native.rect.width, 1
          assert_in_delta buttons.first.native.rect.y, buttons.last.native.rect.y, 1
          assert_in_delta actions.native.rect.x, buttons.first.native.rect.x, 1
          assert_in_delta actions.native.rect.x + actions.native.rect.width, buttons.last.native.rect.x + buttons.last.native.rect.width, 1
          actions.all(".danger-form-action .button").each do |button|
            assert_in_delta actions.native.rect.x, button.native.rect.x, 1
            assert_in_delta actions.native.rect.width, button.native.rect.width, 1
          end
        end
        next unless path == edit_admin_trip_path(trips(:yosemite))

        setting = find(".report-auto-setting")
        checkbox = setting.find("input[type='checkbox']")
        copy = setting.find("label span")
        assert_operator copy.native.rect.x, :>, checkbox.native.rect.x + checkbox.native.rect.width
        assert_in_delta copy.native.rect.y, checkbox.native.rect.y, 4
        before = checkbox.checked?
        copy.click
        assert_equal !before, checkbox.checked?
      end
    end
  end

  test "admin directories and user history show complete records without sideways scrolling" do
    User.create!(first_name: "Alexandria", last_name: "Very-Long-Climbing-Partner-Name",
      email: "alexandria.very-long-climbing-partner-name@example.com", password: "password")
    attach_test_waiver_to(create_campsite_signup!(campsite: campsites(:yosemite_a), user: users(:sam)))
    TripDetailsEmailTemplate.ensure_defaults!

    {
      "users" => admin_users_path,
      "user detail" => admin_user_path(users(:sam)),
      "partners" => admin_partner_companies_path,
      "email templates" => admin_trip_details_email_templates_path
    }.each do |name, path|
      visit path
      assert_selector ".admin-record-table tbody tr"
      [ 320, 390 ].each do |width|
        page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: width, height: 844, deviceScaleFactor: 1, mobile: false)
        assert_operator page.evaluate_script("document.documentElement.scrollWidth - innerWidth"), :<=, 0, "#{name} page at #{width}px"
        all(".admin-record-table").each do |table|
          assert_equal "block", table.native.css_value("display"), "#{name} table at #{width}px"
          assert_operator table.evaluate_script("this.scrollWidth - this.clientWidth"), :<=, 1, "#{name} table at #{width}px"
          table.all(":scope > tbody > tr > td").each do |cell|
            assert_operator cell.evaluate_script("this.scrollWidth - this.clientWidth"), :<=, 1, "#{name} cell #{cell.text} at #{width}px"
          end
        end
      end
    end
  end
end

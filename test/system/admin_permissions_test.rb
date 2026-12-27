require "application_system_test_case"

class AdminPermissionsTest < ApplicationSystemTestCase
  test "Backend links to a responsive permission comparison" do
    log_in_as users(:alex)
    visit admin_trips_path
    find(".admin-nav summary", text: "Backend").click
    click_link "Permissions"
    assert_selector ".permissions h2", text: "Permissions"
    [ 1440, 980, 760, 360 ].each do |width|
      page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: width, height: 900, deviceScaleFactor: 1, mobile: width <= 760)
      assert_selector ".permissions table", count: 4
      [ "Club payment provider", "Individual payment providers" ].each do |task|
        within(find(".permissions tbody tr", text: task)) do
          if task == "Club payment provider"
            assert_selector "td[data-label='Technical Admin']", exact_text: "View"
          else
            assert_selector "td[data-label='Technical Admin'] .visually-hidden", text: "No access", visible: :all
          end
          assert_selector "td[data-label='Finance Admin']", exact_text: "View"
          assert_selector "td[data-label='Super Admin']", exact_text: "Edit"
        end
      end
      assert page.evaluate_script("document.documentElement.scrollWidth <= innerWidth"), "Page overflow at #{width}"
      assert page.evaluate_script("Array.from(document.querySelectorAll('.permissions table, .permissions td')).every(e => e.scrollWidth <= e.clientWidth + 1)"), "Table overflow at #{width}"
      assert_equal(width <= 980 ? "grid" : "table-row", find(".permissions tbody tr", match: :first).evaluate_script("getComputedStyle(this).display"))
      save_screenshot(Rails.root.join("tmp/screenshots/permissions-#{width}.png"))
    end
  ensure
    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
  end
end

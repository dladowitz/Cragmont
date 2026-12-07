require "application_system_test_case"

class EventCoordinatorSearchTest < ApplicationSystemTestCase
  test "filtered coordinators appear immediately below the search field" do
    10.times do |index|
      User.create!(first_name: "Climber #{index}", last_name: "Example", password: "password")
    end
    log_in_as users(:alex)
    visit edit_admin_trip_path(trips(:yosemite))

    [ 1440, 760, 360 ].each do |width|
      page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: width, height: 900, deviceScaleFactor: 1, mobile: false)

      within ".coordinator-picker" do
        find("[role=combobox]").send_keys(:return)
        search = find(".participant-picker-search:focus")
        list = find(".participant-picker-list")
        assert_operator list.evaluate_script("this.scrollHeight"), :>, list.evaluate_script("this.clientHeight")
        list.execute_script("this.scrollTop = this.scrollHeight")

        search.set("Climber")
        assert_selector "[role=option]", count: 10
        assert_equal 0, list.evaluate_script("this.scrollTop")

        search.set("SAM LEE")
        assert_selector "[role=option]", count: 1
        result = find("[role=option]", text: "Sam Lee")
        gap = result.native.rect.y - (search.native.rect.y + search.native.rect.height)
        assert_includes 0..12, gap, "Expected the match next to the search field at #{width}px"
        assert_equal 0, list.evaluate_script("this.scrollTop")

        search.set("no matching coordinator")
        assert_text "No coordinators found."
        assert_no_selector "[role=option]"
        assert_equal list.evaluate_script("this.clientHeight"), list.evaluate_script("this.scrollHeight")

        search.set("")
        assert_selector "[role=option]", count: 13
        assert_no_text "No coordinators found."

        search.set("sam@example.com")
        search.send_keys(:tab)
        find("[role=option]:focus", text: "Sam Lee").send_keys(:return)
        assert_selector "[role=combobox]:focus[aria-expanded=false]", text: "Sam Lee"
        assert_equal users(:sam).id.to_s, find("#trip_campsite_coordinator_id", visible: :hidden).value
      end
    end
  ensure
    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
  end
end

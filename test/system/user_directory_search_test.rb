require "application_system_test_case"

class UserDirectorySearchTest < ApplicationSystemTestCase
  test "user directory filters as admins type on desktop and mobile" do
    log_in_as users(:alex)
    visit admin_users_path

    [ 1440, 760, 360 ].each do |width|
      page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: width, height: 900, deviceScaleFactor: 1, mobile: false)
      search = find_field("Search users")
      search.set("  RIVERA  ")
      within "#user-directory-results" do
        assert_link "Alex Rivera"
        assert_no_link "Sam Lee"
      end
      assert_operator page.evaluate_script("document.documentElement.scrollWidth"), :<=, width

      search.set("sam@example.com")
      within "#user-directory-results" do
        assert_link "Sam Lee"
        assert_no_link "Alex Rivera"
      end

      search.set("no matching user")
      assert_selector "[role=status]", text: "No users found."
      assert_no_selector "#user-directory-results"

      search.set("")
      assert_no_text "No users found."
      within "#user-directory-results" do
        assert_link "Alex Rivera"
        assert_link "Sam Lee"
      end
    end
  ensure
    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
  end
end

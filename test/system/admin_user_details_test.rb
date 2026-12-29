require "application_system_test_case"

class AdminUserDetailsTest < ApplicationSystemTestCase
  test "user values align and keep space after the widest label" do
    user = users(:sam)
    user.roles = [ roles(:trip_admin), roles(:finance_admin), roles(:technical_admin) ]
    directory = Object.new
    directory.define_singleton_method(:memberships) do |_email|
      { "Members" => :matched, "Everyone Email Group" => :matched, "Welcome Wagon" => :matched, "Leaders" => :matched }
    end
    CccMembersDirectory.define_singleton_method(:new) { directory }
    log_in_as users(:alex)
    visit admin_user_path(user)
    assert_selector ".admin-user-details dt", exact_text: "Cragmont site roles"
    assert_selector ".admin-user-details dd", text: "Technical Admin"
    assert_selector ".admin-user-details > div:nth-child(5) dt", exact_text: "Google Groups"
    assert_selector "#user-google-groups", text: "Members, Everyone Email Group, Welcome Wagon, and Leaders"
    [ 320, 360, 375, 390, 760, 1024, 1440 ].each do |width|
      page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: width, height: 900,
        deviceScaleFactor: 1, mobile: width < 760)
      assert page.evaluate_script(<<~JS), "Crowded user details at #{width}px"
        (() => {
          const rows = Array.from(document.querySelectorAll(".admin-user-details > div"))
          const left = rows[0].querySelector("dd").getBoundingClientRect().left
          return document.documentElement.scrollWidth <= innerWidth && rows.every(row => {
            const label = row.querySelector("dt")
            const value = row.querySelector("dd").getBoundingClientRect()
            const range = document.createRange()
            range.selectNodeContents(label)
            const text = range.getBoundingClientRect()
            return Math.abs(value.left - left) < 1 && (innerWidth <= 360
              ? value.top >= text.bottom
              : value.left - text.right >= (innerWidth >= 800 ? 23 : 15))
          })
        })()
      JS
    end
  ensure
    CccMembersDirectory.singleton_class.remove_method(:new)
    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
  end
end

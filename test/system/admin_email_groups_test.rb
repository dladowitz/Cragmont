require "application_system_test_case"

class AdminEmailGroupsTest < ApplicationSystemTestCase
  test "admin can add and remove using both checkboxes on phones and desktop" do
    user = users(:sam)
    user.update!(email: "#{"rock" * 15}@example.org")
    selected = { "club_email" => false, "welcome_wagon" => false, "leaders" => true }
    writes = []
    AdminEmailGroup.define_singleton_method(:new) do |name|
      client = Object.new
      client.define_singleton_method(:status) { |_| selected.fetch(name) ? :subscribed : :unsubscribed }
      client.define_singleton_method(:apply) do |address, add:|
        writes << [ name, address, add ]
        selected[name] = add
        add ? :added : :removed
      end
      client
    end
    log_in_as users(:alex)
    [ 320, 390, 760, 1440 ].each do |width|
      page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: width, height: 890,
        deviceScaleFactor: 1, mobile: width < 760)
      visit edit_admin_user_path(user)
      assert_selector ".user-google-groups legend", exact_text: "CCC Google Groups"
      assert_selector ".user-google-groups .ccc-members-status strong", exact_text: "Members"
      assert_selector "legend", text: "Cragmont site roles"
      assert_selector "h2.page-title-with-icon svg[aria-hidden=true]"
      assert_unchecked_field "Welcome Wagon"
      assert_checked_field "Leaders"
      assert page.evaluate_script("document.documentElement.scrollWidth <= innerWidth")
      assert_unchecked_field "Everyone Email Group"
      check "Everyone Email Group"
      check "Welcome Wagon"
      uncheck "Leaders"
      click_button "Update User"
      assert_current_path admin_user_path(user)
      assert_text "User and Google Groups updated."
      assert_no_selector "#admin-email-groups"
      visit edit_admin_user_path(user)
      assert_selector "#groups_welcome_wagon[checked]"
      assert_checked_field "Welcome Wagon"
      assert_unchecked_field "Leaders"
      assert_checked_field "Everyone Email Group"
      uncheck "Everyone Email Group"
      uncheck "Welcome Wagon"
      check "Leaders"
      click_button "Update User"
      assert_current_path admin_user_path(user)
      assert_text "User and Google Groups updated."
      assert_no_selector "#admin-email-groups"
      visit edit_admin_user_path(user)
      assert_selector "#groups_welcome_wagon:not([checked])"
      assert_unchecked_field "Everyone Email Group"
      assert_unchecked_field "Welcome Wagon"
      assert_checked_field "Leaders"
    end
    assert_equal 24, writes.size
    assert_equal [ user.email ], writes.map(&:second).uniq
    visit profile_path
    assert_no_selector "#admin-email-groups"
  ensure
    AdminEmailGroup.singleton_class.remove_method(:new)
    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
  end
end

require "application_system_test_case"

class SignupMembershipSystemTest < ApplicationSystemTestCase
  test "profile loads Google state and can leave and rejoin the club group without changing membership" do
    email = users(:alex).email
    calls = []
    subscribed = true
    client = Object.new
    client.define_singleton_method(:status) { |_| subscribed ? :subscribed : :unsubscribed }
    client.define_singleton_method(:apply) do |address, add:|
      calls << [ address, add ]
      subscribed = add
      add ? :added : :removed
    end
    simulate_group_writes_enabled
    ClubEmailGroup.define_singleton_method(:new) { client }
    log_in_as users(:alex)
    [ 320, 390, 1440 ].each do |width|
      page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: width, height: 860,
        deviceScaleFactor: 1, mobile: width < 760)
      visit profile_path
      assert_selector ".profile-details #club-email-group", text: "Subscribed"
      assert_no_field "Sign up for the email group"
      click_link "Edit profile"
      assert_checked_field "Sign up for the email group", exact: true
      dimensions = find(".club-email-setting").evaluate_script(<<~JS)
        (() => {
          const label = this.querySelector("label").getBoundingClientRect()
          const text = this.querySelector("label span").getBoundingClientRect()
          const help = this.querySelector("#club-email-help").getBoundingClientRect()
          const gap = help.top - text.bottom
          return [label.height, gap]
        })()
      JS
      assert_operator dimensions.first, :>=, 44
      assert_includes 0..6, dimensions.last, "Spacing at #{width}px"
      assert page.evaluate_script("document.documentElement.scrollWidth <= innerWidth")
      uncheck "Sign up for the email group"
      click_button "Update profile"
      assert_text "You’re unsubscribed"
      find(".flash-dismiss").click if has_selector?(".flash-dismiss", wait: 0)
      assert_no_selector ".flash-text"
      assert_selector ".profile-details #club-email-group", text: "Not subscribed"
      click_link "Edit profile"
      assert_unchecked_field "Sign up for the email group"
      check "Sign up for the email group"
      click_button "Update profile"
      assert_text "You’re subscribed"
      assert_selector ".profile-details #club-email-group", text: "Subscribed"
      assert users(:alex).reload.member?
    end
    assert_equal [ [ email, false ], [ email, true ] ] * 3, calls
  ensure
    ClubEmailGroup.singleton_class.remove_method(:new)
    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
  end

  test "participants see the shorter checkbox label in Edit profile" do
    client = Object.new
    client.define_singleton_method(:status) { |_| :unsubscribed }
    simulate_group_writes_enabled
    ClubEmailGroup.define_singleton_method(:new) { client }
    log_in_as users(:sam)
    [ 320, 1440 ].each do |width|
      page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: width, height: 860,
        deviceScaleFactor: 1, mobile: width < 760)
      visit edit_profile_path
      assert_unchecked_field "Sign up for the email group", exact: true
      assert_no_text "Everyone Email Group"
      assert_selector "#club-email-help", exact_text: "Check to join or uncheck to leave. You can also unsubscribe at the bottom of every email."
      assert page.evaluate_script("document.documentElement.scrollWidth <= innerWidth")
    end
  ensure
    ClubEmailGroup.singleton_class.remove_method(:new)
    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
  end

  test "group owners see their role on profile and an explanation instead of a removal checkbox" do
    client = Object.new
    client.define_singleton_method(:status) { |_| :owner }
    simulate_group_writes_enabled
    ClubEmailGroup.define_singleton_method(:new) { client }
    log_in_as users(:alex)
    [ 320, 1440 ].each do |width|
      page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: width, height: 860,
        deviceScaleFactor: 1, mobile: width < 760)
      visit profile_path
      assert_selector ".profile-details dt", exact_text: "Everyone Email Group"
      assert_selector ".profile-details #club-email-group", text: "In group (owner)"
      assert page.evaluate_script("document.documentElement.scrollWidth <= innerWidth")
      click_link "Edit profile"
      assert_selector "#edit-club-email-group strong", exact_text: "Everyone Email Group"
      assert_selector "#edit-club-email-group", text: "You’re a group owner. Change your role in Google Groups."
      assert_no_field "Sign up for the email group"
      assert page.evaluate_script("document.documentElement.scrollWidth <= innerWidth")
    end
  ensure
    ClubEmailGroup.singleton_class.remove_method(:new)
    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
  end

  test "new users reach trips immediately at phone and desktop widths" do
    simulate_group_writes_enabled
    [ 320, 390, 1440 ].each do |width|
      page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: width, height: 860,
        deviceScaleFactor: 1, mobile: width < 760)
      visit new_registration_path
      assert page.evaluate_script("document.documentElement.scrollWidth <= innerWidth")
      assert_checked_field "Sign up for the Everyone Email Group"
      assert_text "You can unsubscribe at the bottom of every group email or in Edit profile."
      uncheck "Sign up for the Everyone Email Group" if width == 390
      email = "climber-#{width}@example.com"
      fill_in "user_first_name", with: "Pat"
      fill_in "user_last_name", with: "Rock"
      fill_in "user_email", with: email
      fill_in "user_password", with: "password"
      fill_in "user_password_confirmation", with: "password"
      click_button "Create account"
      assert_current_path trips_path
      user = User.find_by!(email: email)
      assert_not user.member?
      assert_equal "pending", user.directory_membership_status
      assert_equal width != 390, user.club_email_group_signup == "requested"
      visit profile_path
      assert_text email
      page.driver.browser.manage.delete_all_cookies
    end
  ensure
    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
  end
end

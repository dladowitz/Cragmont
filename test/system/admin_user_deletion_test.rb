require "application_system_test_case"

class AdminUserDeletionTest < ApplicationSystemTestCase
  test "canceling the delete dialog preserves the user and confirming deletes the user" do
    user = User.create!(first_name: "Unused", last_name: "Person", password: "password")
    log_in_as users(:alex)
    visit admin_user_path(user)

    [ 1440, 760, 360 ].each do |width|
      page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: width, height: 900, deviceScaleFactor: 1, mobile: false)
      trigger = find_button("Delete user", exact: true)
      trigger.send_keys(:return)
      within "#delete-user-dialog[open]" do
        assert_text "Unused Person"
        cancel = find("button:focus", text: "Cancel", exact_text: true)
        confirm = find_button("Delete user", exact: true)
        assert_in_delta cancel.native.rect.width, confirm.native.rect.width, 1
        cancel.send_keys(:escape)
      end
      assert_no_selector "#delete-user-dialog[open]"
      assert_selector "button[aria-controls=delete-user-dialog]:focus"
      assert User.exists?(user.id)
    end

    click_button "Delete user", exact: true
    within "#delete-user-dialog[open]" do
      click_button "Cancel"
    end
    assert_no_selector "#delete-user-dialog[open]"
    assert User.exists?(user.id)

    click_button "Delete user", exact: true
    within "#delete-user-dialog[open]" do
      click_button "Delete user", exact: true
    end
    assert_current_path admin_users_path
    assert_no_link "Unused Person"
    refute User.exists?(user.id)
  ensure
    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
  end
end

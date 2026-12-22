require "application_system_test_case"

class AdminUserDeletionTest < ApplicationSystemTestCase
  test "protected account keeps a disabled delete button with the reason on focus and hover" do
    admin = assign_role(users(:alex), :platform_admin)
    log_in_as admin
    visit admin_user_path(admin)
    reason = "Remove Super Admin access under Sensitive Admins before deleting this account."
    assert_button "Delete user", disabled: true
    assert_no_selector "#delete-user-dialog", visible: :all
    assert_no_selector ".user-detail-header p", text: reason
    tooltip = find(".user-detail-header .disabled-tooltip[aria-label='#{reason}']")
    [ 1440, 760, 360 ].each do |width|
      page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: width, height: 900, deviceScaleFactor: 1, mobile: false)
      find_link("Edit user").send_keys(:tab)
      assert_selector ".disabled-tooltip:focus"
      assert_equal %("#{reason}"), tooltip.evaluate_script("getComputedStyle(this, '::after').content")
      tooltip.send_keys(:tab)
      tooltip.hover
      assert_selector ".disabled-tooltip:hover"
      assert page.evaluate_script("document.documentElement.scrollWidth <= window.innerWidth")
      tooltip.click
      assert_selector ".disabled-tooltip:focus"
      assert_no_selector "dialog[open]"
      save_screenshot(Rails.root.join("tmp/screenshots/protected-account-#{width}.png"))
    end
  ensure
    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
  end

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

  test "Super Admin can review deleted accounts, cancel permanent deletion and restore" do
    admin = users(:alex)
    admin.roles << roles(:platform_admin)
    user = User.create!(first_name: "Former", last_name: "Participant", email: "long.email.address.at.the.crag@example.com", password: "password")
    user.soft_delete!
    log_in_as admin
    visit admin_users_path
    find(".admin-nav summary", text: "Backend").click
    click_link "Deleted Users"
    assert_current_path admin_deleted_users_path

    [ 1440, 980, 760, 717, 360, 344 ].each do |width|
      page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: width, height: 900, deviceScaleFactor: 1, mobile: false)
      assert_text user.email
      assert page.evaluate_script("document.documentElement.scrollWidth <= window.innerWidth"), "Overflow at #{width}px"
      find_button("Delete permanently", exact: true).send_keys(:return)
      within "dialog[open]" do
        assert_text "cannot be undone"
        assert page.evaluate_script("document.querySelector('dialog[open]').scrollWidth <= document.querySelector('dialog[open]').clientWidth")
        find("button:focus", text: "Cancel").send_keys(:escape)
      end
      assert_no_selector "dialog[open]"
      assert User.deleted.exists?(user.id)
    end

    click_button "Restore", exact: true
    assert_text "No deleted accounts."
    assert User.exists?(user.id)
  ensure
    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
  end
end

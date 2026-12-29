require "application_system_test_case"

class CccGroupChangesSystemTest < ApplicationSystemTestCase
  test "membership changes require an explicit accessible removal confirmation at phone through desktop widths" do
    simulate_group_writes_enabled
    log_in_as users(:alex)
    user = users(:sam)
    user.update!(email: "#{"climber" * 8}@example.org")
    [ 320, 360, 760, 1440 ].each do |width|
      page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: width, height: 890,
        deviceScaleFactor: 1, mobile: width < 980)
      visit edit_admin_user_path(user)
      check_fit
      assert_selector "fieldset[aria-describedby='club-member-sync'] > #club-member-sync",
        text: /sync with the CCC Members Google Group\.\s+Yes attempts to add the saved email address\.\s+No attempts to remove it\./
      assert_selector "#club-member-sync", text: "Cragmont matches only the exact email address. First and last names are ignored."
      assert page.evaluate_script(<<~JS)
        (() => {
          const note = document.getElementById("club-member-sync")
          const box = note.closest("fieldset")
          const rect = note.getBoundingClientRect()
          return rect.top >= box.querySelector("label:last-of-type").getBoundingClientRect().bottom &&
            rect.bottom <= box.getBoundingClientRect().bottom
        })()
      JS
      choose "Yes", exact: true
      click_button "Update User"
      assert_current_path admin_user_path(user)
      assert_text /pending/i
      assert_selector ".user-membership-history > h2", exact_text: "CCC Google Groups Sync"
      assert_no_selector ".user-membership-history ~ .panel"
      check_fit
      visit edit_admin_user_path(user)
      assert_selector ".user-google-groups summary", text: "Members sync history"
      choose "No", exact: true
      click_button "Update User"
      assert_selector "dialog[open] #group-removal-title", text: "Remove club membership?"
      assert_selector "dialog button:focus", text: "Cancel"
      assert_selector "dialog", text: user.email
      assert page.evaluate_script("document.querySelector('dialog[open]').scrollWidth <= document.querySelector('dialog[open]').clientWidth")
      page.send_keys(:escape)
      assert_no_selector "dialog[open]"
      assert_selector "input[type=submit]:focus"
      assert user.reload.member?
      click_button "Update User"
      within "dialog[open]" do
        click_button "Cancel"
      end
      assert_no_selector "dialog[open]"
      click_button "Update User"
      click_button "Save and remove"
      assert_current_path admin_user_path(user)
      assert_text "Previous requests"
      check_fit
      assert_not user.reload.member?
    end
  ensure
    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
  end

  test "disabled writes are explained on signup, profile, user details, and membership removal" do
    [ 320, 1440 ].each do |width|
      page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: width, height: 890,
        deviceScaleFactor: 1, mobile: width < 980)
      visit new_registration_path
      assert_selector "#club-email-note", text: "Google Groups writes are disabled"
      assert_selector "#user_subscribe[disabled]"
      page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
      log_in_as users(:alex)
      page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: width, height: 890,
        deviceScaleFactor: 1, mobile: width < 980)
      visit profile_path
      assert_selector "div#club-email-group", text: "Google Groups writes are disabled"
      visit edit_profile_path
      assert_selector "div#edit-club-email-group", text: "Google Groups writes are disabled"
      user = users(:sam)
      user.update_columns(member: true)
      visit admin_user_path(user)
      assert_text "Google Groups writes are disabled"
      visit edit_admin_user_path(user)
      assert_selector "#club-member-sync", text: "Google Groups writes are disabled"
      assert_selector "#admin-groups-note", text: "Google Groups writes are disabled"
      check_fit
      choose "No", exact: true
      click_button "Update User"
      assert_selector "dialog[open]", text: "Google Groups writes are disabled"
      within("dialog[open]") { click_button "Cancel", exact: true }
      page.driver.browser.manage.delete_all_cookies
    end
  ensure
    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
  end

  private

  def check_fit
    assert_selector "h2.page-title-with-icon svg[aria-hidden=true]"
    assert page.evaluate_script("document.documentElement.scrollWidth <= innerWidth"), current_path
  end
end

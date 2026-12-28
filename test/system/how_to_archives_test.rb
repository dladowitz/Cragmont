require "application_system_test_case"

class HowToArchivesTest < ApplicationSystemTestCase
  test "admin can cancel, archive, restore and delete from the article lists" do
    log_in_as users(:alex)
    guide = HowTo.new
    guide.save_content!(title: "Rope guide", version: 0, permissions: [], steps: [ { text: "Pack" } ])
    page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: 320, height: 800, deviceScaleFactor: 1, mobile: true)
    visit admin_how_tos_path
    assert_checked_field "Published"
    assert_checked_field "Draft"
    assert_unchecked_field "Archived"
    uncheck "Draft"
    assert_no_link "Rope guide"
    uncheck "Published"
    assert_text "Select an article status"
    check "Draft"
    assert_link "Rope guide"
    click_button "Archive", exact: true
    assert_selector "dialog[open] h2", text: "Rope guide"
    assert_selector "dialog[open] button:focus", text: "Cancel"
    page.send_keys(:escape)
    assert_no_selector "dialog[open]"
    click_button "Archive", exact: true
    click_button "Archive article"
    assert_no_link "Rope guide"
    check "Archived"
    assert_link "Rope guide"
    assert page.evaluate_script("document.documentElement.scrollWidth <= innerWidth")
    click_button "Restore as draft"
    assert_link "Edit", href: edit_admin_how_to_path(guide)
    click_button "Archive", exact: true
    click_button "Archive article"
    assert_no_link "Rope guide"
    check "Archived"
    click_button "Delete", exact: true
    click_button "Cancel"
    assert guide.reload.archived?
    click_button "Delete", exact: true
    click_button "Delete permanently"
    assert_text "No archived articles."
    assert_not HowTo.exists?(guide.id)
  ensure
    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
  end
end

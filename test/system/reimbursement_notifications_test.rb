require "application_system_test_case"

class ReimbursementNotificationsTest < ApplicationSystemTestCase
  test "both queues let a global admin select, cancel and clear notifications on desktop and phone" do
    admin = assign_role(users(:alex), :platform_admin)
    admin.roles << roles(:trip_admin)
    log_in_as(admin)
    [ admin_campsite_reviews_path, admin_reimbursement_requests_path ].each do |path|
      visit path
      click_link "Notify admins"
      heading = path == admin_campsite_reviews_path ? "Campsite Review · Notify Admins" : "Reimbursement Requests · Notify Admins"
      assert_selector "h2", exact_text: heading
      [ 1440, 760, 360, 320 ].each do |width|
        page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: width, height: 900, deviceScaleFactor: 1, mobile: width <= 760)
        assert page.evaluate_script("document.documentElement.scrollWidth <= innerWidth")
        assert_operator find(".reimbursement-notifications .checkbox-field").native.rect.height, :>=, 44
        assert_text "#{admin.full_name} (Super Admin, Site Admin, Trip Admin)"
        label = find(".reimbursement-notifications .checkbox-field > span", text: admin.full_name)
        assert_equal "700", label.find("strong", exact_text: admin.full_name).evaluate_script("getComputedStyle(this).fontWeight")
        assert_equal "400", label.evaluate_script("getComputedStyle(this).fontWeight")
        legend = find(".reimbursement-notifications legend")
        assert_equal "400", legend.evaluate_script("getComputedStyle(this).fontWeight")
        question = legend.native.rect
        assert_in_delta 18, find(".reimbursement-notifications .checkbox-field", match: :first).native.rect.y - question.y - question.height, 1
        assert_no_selector ".reimbursement-notifications .panel-header p"
        title = find(".reimbursement-notifications h2")
        assert title.evaluate_script("this.scrollWidth <= this.clientWidth && this.scrollHeight <= this.clientHeight + 1")
        max_lines = path == admin_reimbursement_requests_path && width <= 360 ? 2 : 1
        assert title.evaluate_script("this.offsetHeight <= parseFloat(getComputedStyle(this).lineHeight) * #{max_lines} + 1")
      end
      assert_unchecked_field admin.full_name
      check admin.full_name
      click_link "Cancel"
      assert_current_path path
      click_link "Notify admins"
      assert_unchecked_field admin.full_name
      check admin.full_name
      click_button "Save changes"
      assert_current_path path
      click_link "Notify admins"
      assert_checked_field admin.full_name
      uncheck admin.full_name
      click_button "Save changes"
      assert_current_path path
      assert_empty ReimbursementSubscription.all
    end
  ensure
    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
  end
end

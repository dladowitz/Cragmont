require "application_system_test_case"
require_relative "../support/paypal_payout_test_helper"

class AdminJobsTest < ApplicationSystemTestCase
  include PaypalPayoutTestHelper

  test "payout pause reason and saved preferences are independent" do
    users(:alex).roles = [ roles(:platform_admin) ]
    log_in_as users(:alex)
    with_paypal_env(PAYPAL_CHECKOUT_ENABLED: "true", PAYPAL_PAYOUTS_ENABLED: "false") do
      visit admin_jobs_path
      assert_selector "#reconcile_paypal_checkout code", exact_text: "PAYPAL_CHECKOUT_ENABLED=true"
      within "#reconcile_paypal_payouts" do
        assert_text "Automatic runs paused. Automated PayPal payouts are disabled in this environment."
        assert_checked_field "Enable when payouts are available"
        assert_text "PAYPAL_PAYOUTS_ENABLED=false"
        assert_button "Run now", disabled: true
        assert_select "Run every", selected: "15 minutes"
        select "30 minutes", from: "Run every"
        click_button "Save schedule"
      end
      assert_text "PayPal payout reconciliation schedule saved."
    end
    with_paypal_env(PAYPAL_CHECKOUT_ENABLED: "false", PAYPAL_PAYOUTS_ENABLED: "true") do
      page.refresh
      within "#reconcile_paypal_payouts" do
        assert_text "PAYPAL_PAYOUTS_ENABLED=true"
        assert_button "Run now", disabled: false
        assert_no_selector ".warning-status"
        assert_checked_field "Enable when payouts are available"
        assert_select "Run every", selected: "30 minutes"
        uncheck "Enable when payouts are available"
        click_button "Save schedule"
      end
      assert_text "Paused in Jobs."
    end
  end

  test "Backend and Support work across screen sizes and schedules persist" do
    users(:alex).roles = [ roles(:platform_admin) ]
    log_in_as users(:alex)
    visit admin_trips_path
    [ 1440, 981, 760, 360 ].each do |width|
      page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: width, height: 900, deviceScaleFactor: 1, mobile: width <= 760)
      find(".admin-nav-toggle").click if width <= 980
      items = all(".admin-nav > details > summary", count: 5)
      assert_equal %w[Trips Club Finances Support Backend], items.map(&:text)
      positions = items.map { |item| width <= 980 ? item.native.rect.y : item.native.rect.x }
      assert positions.each_cons(2).all? { |before, after| before < after }
      find(".admin-nav summary", text: "Trips").send_keys(:return)
      assert_link "Campsite Review", href: admin_campsite_reviews_path
      assert_equal [ "Trips", "Trip Reports", "Campsite Review", "Cancellations" ], all(".admin-nav details[open] a").map(&:text)
      find(".admin-nav summary", text: "Trips").send_keys(:escape)
      find(".admin-nav summary", text: "Club").send_keys(:return)
      assert_equal [ "Users", "Page Copy", "Campgrounds", "Partners", "Waivers" ],
        all(".admin-nav details[open] a").map(&:text)
      assert_no_link "Reimbursement Requests"
      find(".admin-nav summary", text: "Club").send_keys(:escape)
      find(".admin-nav summary", text: "Finances").send_keys(:return)
      within ".admin-nav" do
        assert_equal [ "Reimbursement Requests", "Campsite Reimbursements", "Payment Settings" ], all("details[open] a").map(&:text)
        assert_link "Payment Settings", href: admin_payment_settings_path
        assert_link "Reimbursement Requests", href: admin_reimbursement_requests_path
        assert_link "Campsite Reimbursements", href: admin_campsite_reimbursements_path
      end
      find(".admin-nav summary", text: "Finances").send_keys(:escape)
      find(".admin-nav summary", text: "Support").send_keys(:return)
      assert_link "Help", href: admin_help_requests_path
      find(".admin-submenu summary", exact_text: "How-Tos").send_keys(:enter)
      assert_link "Public Articles", href: admin_how_tos_path(section: "public")
      assert_link "Admin Articles", href: admin_how_tos_path
      find(".admin-nav summary", text: "Support").send_keys(:escape)
      find(".admin-nav summary", text: "Backend").click
      assert_link "Analytics"
      click_link "Jobs"
      assert_selector ".job-schedule", count: 6
      assert_button "Run now", count: 6, disabled: :all
      assert page.evaluate_script("document.documentElement.scrollWidth <= innerWidth"), "Overflow at #{width}"
      save_screenshot(Rails.root.join("tmp/screenshots/jobs-#{width}.png"))
    end
    within "#sync_club_calendar" do
      uncheck "Enabled"
      select "10 minutes", from: "Run every"
      click_button "Save schedule"
    end
    assert_text "Club calendar sync schedule saved."
    page.refresh
    within "#sync_club_calendar" do
      assert_unchecked_field "Enabled"
      assert_select "Run every", selected: "10 minutes"
    end
  ensure
    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
  end
end

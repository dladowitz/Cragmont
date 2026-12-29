require "application_system_test_case"

class AdminUserFinancialActivityTest < ApplicationSystemTestCase
  test "finance follows the campsite link, opens requests and gets back to the user on phones and desktop" do
    user = users(:sam)
    user.update!(first_name: "Jules", last_name: "Eichorn")
    user.create_payout_destination!(wallet: "venmo", identifier: "JulesEichorn", confirmed_at: Time.current)
    admin = assign_role(users(:alex), :finance_admin)
    site = campsites(:yosemite_a)
    site.update!(registered_by: user, registration_fee_cents: 3500)
    site.create_campsite_cancellation!(holder: user, requested_by: admin, reimbursed_cents: 0, estimated_cents: 0, confirmed_at: Time.current)
    expense = user.reimbursement_requests.create!(request_type: "club_expense", expense_date: Date.current,
      description: "Climbing supplies for the spring skills clinic", fees_paid: 47, paid_to: "Dick Leonard")
    log_in_as admin
    visit admin_user_path(user)
    click_link "View financial activity"
    assert_current_path financial_activity_admin_user_path(user)
    assert_selector "h2.page-title-with-icon svg[aria-hidden=true]"
    assert_selector "#campsite-reservations .reservation-name a + .status", text: /Canceled/i
    assert_link "Dick Leonard", href: edit_admin_reimbursement_request_path(expense, status: "all")
    assert_no_text site.trip.name
    [ 1440, 1024, 760, 360, 320 ].each do |width|
      page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: width, height: 960, deviceScaleFactor: 1, mobile: width <= 760)
      assert page.evaluate_script(<<~JS), "Financial activity overflow or misplaced badge at #{width}px"
        (() => {
          const rect = selector => document.querySelector(selector).getBoundingClientRect()
          const name = rect(".reservation-name a"), badge = rect(".reservation-name .status")
          const title = rect(".page-title-with-icon > span"), icon = rect(".page-title-with-icon > svg")
          const fits = Array.from(document.querySelectorAll(".admin-user-history td, .admin-user-history a, .status"))
            .every(el => el.scrollWidth <= el.clientWidth + 1)
          return document.documentElement.scrollWidth <= innerWidth && fits && icon.right <= title.left &&
            (innerWidth > 980 || name.height >= 44) &&
            (badge.left >= name.right && badge.top < name.bottom || innerWidth < 360 && badge.top >= name.bottom)
        })()
      JS
      if [ 360, 1440 ].include?(width)
        page.execute_script("document.getElementById('campsite-reservations').scrollIntoView()")
        save_screenshot(Rails.root.join("tmp/screenshots/user-finance-#{width}.png"))
      end
    end
    find_link("Upper Pines").send_keys(:enter)
    assert_current_path admin_trip_path(site.trip)
    assert_equal "admin-campsite-#{site.id}", URI.parse(page.current_url).fragment
    assert_selector "#admin-campsite-#{site.id}"
    assert find("#admin-campsite-#{site.id}").evaluate_script("this.getBoundingClientRect().top < innerHeight && this.getBoundingClientRect().bottom > 0")
    visit financial_activity_admin_user_path(user)
    click_link "Dick Leonard"
    assert_current_path edit_admin_reimbursement_request_path(expense, status: "all")
    visit financial_activity_admin_user_path(user)
    click_link "Manage reimbursement account"
    assert_no_selector "[data-turbo-confirm]", visible: :all
    click_button "Remove reimbursement account"
    assert_selector "dialog[open]", text: user.full_name
    assert_selector "dialog[open] button:focus", text: "Cancel"
    page.send_keys(:escape)
    assert_no_selector "dialog[open]"
    assert user.reload.payout_destination
    click_link "Cancel"
    assert_current_path financial_activity_admin_user_path(user)
    click_link "Back to user"
    assert_current_path admin_user_path(user)
  ensure
    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
  end
end

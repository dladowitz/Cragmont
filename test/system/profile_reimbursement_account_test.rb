require "application_system_test_case"

class ProfileReimbursementAccountTest < ApplicationSystemTestCase
  test "Edit profile links directly to the account editor and keeps an unsaved draft and deletion separate" do
    member = users(:sam)
    log_in_as member
    [ false, true ].each do |saved|
      member.create_payout_destination!(wallet: "venmo", identifier: "rock-test", confirmed_at: Time.current) if saved
      label = saved ? "Edit reimbursement account" : "Add reimbursement account"
      [ 320, 390, 760, 761, 1440 ].each do |width|
        page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: width, height: 830,
          deviceScaleFactor: 1, mobile: width <= 760)
        visit edit_profile_path
        link = find_link(label, href: edit_profile_payout_destination_path, exact: true)
        assert_no_selector ".profile-editor a[target]"
        assert_operator link.native.rect.height, :>=, 44
        assert_no_selector "form form, form a[href='#{edit_profile_payout_destination_path}']"
        assert page.evaluate_script("document.documentElement.scrollWidth <= innerWidth"), "Overflow at #{width}px"
        assert find(".profile-editor").evaluate_script(<<~JS), "Edit profile spacing at #{width}px"
          (() => {
            const heading = this.querySelector("h1").getBoundingClientRect()
            const header = this.querySelector(".panel-header").getBoundingClientRect()
            const form = this.querySelector("form").getBoundingClientRect()
            const deletion = this.querySelector(".profile-delete").getBoundingClientRect()
            const explanation = this.querySelector(".profile-delete > p").getBoundingClientRect()
            const button = this.querySelector(".profile-delete button").getBoundingClientRect()
            return heading.top - this.getBoundingClientRect().top <= 22 &&
              form.top - header.bottom <= 16 && deletion.top - form.bottom >= 30 &&
              Math.abs(button.left - form.left) < 1 && button.top - explanation.bottom >= 6 &&
              button.top - explanation.bottom <= 10
          })()
        JS
        assert_no_selector "h2", exact_text: "Account"
        assert_text "Delete your account if you want to be off belay."
        find(".profile-delete button[type=button]", text: "Delete account").send_keys(:enter)
        within "dialog[open][aria-labelledby='delete-account-title']" do
          assert_button "Delete account", disabled: true
          assert_selector "button:focus", text: "Cancel"
          fill_in "confirmation_text", with: "Delete"
          assert_button "Delete account", disabled: true
          page.send_keys(:escape)
        end
        assert_selector ".profile-delete button:focus", text: "Delete account"
        link.send_keys(:enter)
        assert_current_path edit_profile_payout_destination_path
        assert_selector "h1", text: "Reimbursement Account"
        assert find("h1.page-title-with-icon").evaluate_script(<<~JS), "Reimbursement account icon at #{width}px"
          (() => {
            const icon = this.querySelector("svg[aria-hidden=true] g").getBoundingClientRect()
            const title = this.querySelector("span").getBoundingClientRect()
            return getComputedStyle(this).fontSize === "32px" && icon.height >= 19 && icon.height <= 25 &&
              icon.right < title.left && Math.abs(icon.y + icon.height / 2 - title.y - title.height / 2) < 2 &&
              title.right <= innerWidth && document.documentElement.scrollWidth <= innerWidth
          })()
        JS
      end
      visit edit_profile_path
      fill_in "First name", with: "Unsaved"
      account = window_opened_by { find_link(label).send_keys(:enter) }
      within_window(account) { assert_current_path edit_profile_payout_destination_path }
      account.close
      assert_current_path edit_profile_path
      assert_field "First name", with: "Unsaved"
      assert_equal "Sam", member.reload.first_name
    end
  ensure
    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
  end

  test "Profile keeps one account action and the full payout identifier inside narrow screens" do
    member = users(:sam)
    log_in_as member
    identifier = "#{"a" * 60}@example.test"
    [ false, true ].each do |saved|
      if saved
        member.create_payout_destination!(wallet: "paypal", paypal_recipient_type: "EMAIL",
          identifier: identifier, confirmed_at: Time.current)
      end
      action = saved ? "Edit reimbursement account" : "Add reimbursement account"
      [ 320, 390, 600, 601, 761, 1440 ].each do |width|
        page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: width, height: 850,
          deviceScaleFactor: 1, mobile: width <= 760)
        visit profile_path
        assert_selector "a[href='#{edit_profile_payout_destination_path}']", count: 1, visible: :all
        within ".profile-details .profile-reimbursement-account" do
          assert_selector "dt", text: "Reimbursement account"
          if saved
            value = find(".payout-destination-value")
            assert_equal "PayPal: #{identifier}", value.text
            assert value.evaluate_script("this.scrollWidth <= this.clientWidth")
          else
            assert_no_selector ".payout-destination-value"
            assert_text "Not set up"
          end
          assert_no_link action
        end
        within ".profile-finance-links" do
          link = find_link(action, exact: true, href: edit_profile_payout_destination_path)
          assert_operator link.native.rect.height, :>=, 44
          assert link.evaluate_script("this.getBoundingClientRect().right <= innerWidth")
          assert page.evaluate_script("document.documentElement.scrollWidth <= innerWidth"), "Profile overflow at #{width}px"
          link.send_keys(:enter)
        end
        assert_current_path edit_profile_payout_destination_path
      end
    end
  ensure
    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
  end
end

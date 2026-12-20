require "application_system_test_case"

class SensitiveAdminsTest < ApplicationSystemTestCase
  test "technical self removal can be cancelled or confirmed and returns to a safe destination" do
    actor = users(:sam)
    actor.roles = [ roles(:technical_admin) ]
    log_in_as actor
    visit admin_sensitive_admins_path
    within(".technical-roster") { click_button "Remove" }
    within("dialog[open]") do
      assert_selector "h2", exact_text: "You are removing yourself"
      assert_selector "h2 + p", exact_text: "You may lose access to this page."
      assert_text "Technical Admin role"
      assert_text "lose access to many admin tools"
      assert_text "individual payment settings"
      click_button "Cancel"
    end
    assert actor.reload.technical_admin?
    within(".technical-roster") { click_button "Remove" }
    within("dialog[open]") { click_button "Remove myself" }
    assert_current_path root_path
    assert_not actor.reload.technical_admin?
  end

  test "self removal warns about overlapping privileges for all three roles" do
    actor = users(:alex)
    actor.roles = Role.where(slug: Role::SENSITIVE_SLUGS)
    users(:sam).roles = [ roles(:platform_admin) ]
    log_in_as actor
    visit admin_sensitive_admins_path
    [ "technical", "financial", "super-admin" ].each do |kind|
      find(".#{kind}-roster li", text: actor.full_name).find(".removal-trigger").click
      within("dialog[open]") do
        assert_selector "h2", exact_text: "You are removing yourself"
        assert_selector "h2 + p", exact_text: "You may lose access to this page."
        assert_text(kind == "super-admin" ? "Your Technical Admin role keeps" : "Your Super Admin role still")
        assert_button "Remove myself"
        click_button "Cancel"
      end
    end
    assert_equal 3, actor.reload.roles.size
  end

  test "Super Admin review is explicit and reversible and both sensitive roles can be removed" do
    actor = users(:alex)
    target = users(:sam)
    actor.roles = [ roles(:platform_admin) ]
    target.roles = [ roles(:technical_admin) ]
    log_in_as actor
    visit admin_sensitive_admins_path
    click_link "View permissions"
    assert_current_path admin_permissions_path
    visit admin_sensitive_admins_path
    assert_selector "#super-admins .removal-trigger[disabled]"
    find("#super_user_id option[value='#{target.id}']", visible: :all).select_option
    [ 360, 1440 ].each do |width|
      page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: width, height: 900, deviceScaleFactor: 1, mobile: width <= 760)
      click_button "Add Super Admin"
      within("dialog[open]") do
        assert_text target.full_name
        assert_text target.email
        assert_text "full access"
        assert_selector "button:focus", text: "Cancel"
        assert page.evaluate_script("document.querySelector('dialog[open]').getBoundingClientRect().width <= innerWidth")
        save_screenshot(Rails.root.join("tmp/screenshots/super-grant-#{width}.png"))
        width == 360 ? click_button("Cancel") : find("button:focus").send_keys(:escape)
      end
      assert_no_selector "dialog[open]"
      assert_not target.reload.platform_admin?
    end
    click_button "Add Super Admin"
    within("dialog[open]") { click_button "Add Super Admin" }
    assert_selector ".super-admin-roster li", text: target.full_name
    assert target.reload.platform_admin?
    [ "super-admin", "technical" ].each do |kind|
      row = ".#{kind}-roster li"
      find(row, text: target.full_name).find(".removal-trigger").click
      within("dialog[open]") do
        assert_text target.email
        assert_no_text "You are removing yourself"
        assert_no_text "You may lose access to this page."
        click_button "Cancel"
      end
      assert_selector row, text: target.full_name
      find(row, text: target.full_name).find(".removal-trigger").click
      within("dialog[open]") { click_button "Remove" }
      assert_no_selector row, text: target.full_name
    end
    assert_empty target.reload.roles
    assert actor.reload.platform_admin?
  ensure
    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
  end

  test "site admins can read live data without seeing mutation controls" do
    log_in_as users(:alex)
    visit admin_memory_path
    assert_text "Monitoring disabled."
    assert_no_selector ".memory form"
    visit admin_jobs_path
    assert_text "Saved schedule"
    assert_no_selector ".job-schedule form"
  end

  test "all rosters place the caution first and keep long details and removal controls aligned" do
    accounts = [ users(:alex), users(:sam), User.create!(first_name: "Alexandria", last_name: "Longclimbingclubname",
      email: "longwordfortestingnarrowmobilelayouts@example.test", password: "password") ]
    accounts.each { |account| account.roles = Role.where(slug: Role::SENSITIVE_SLUGS) }
    log_in_as users(:alex)
    visit admin_sensitive_admins_path
    [ 360, 760, 1440 ].each do |width|
      page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: width, height: 1050, deviceScaleFactor: 1, mobile: width <= 760)
      assert_selector "section > h3 + .sensitive-caution ~ .sensitive-roster + form", count: 3
      assert_equal [ "rgb(255, 248, 219)" ], all(".sensitive-caution").map { |box| box.evaluate_script("getComputedStyle(this).backgroundColor") }.uniq
      assert_selector ".sensitive-roster li strong", count: 9
      assert_selector ".sensitive-roster li span.muted", count: 9
      buttons = all(".financial-roster button", exact_text: "Remove", count: 3)
      assert_equal 1, buttons.map { |button| button.native.rect.x }.uniq.size
      assert_includes buttons.first["aria-label"], "Remove Finance Admin access for"
      assert_operator buttons.first.native.rect.height, :>=, 44 if width < 981
      assert page.evaluate_script("document.documentElement.scrollWidth <= innerWidth")
      find("#financial").evaluate_script("this.scrollIntoView({block:'start', behavior:'instant'})")
      save_screenshot(Rails.root.join("tmp/screenshots/financial-list-#{width}.png"))
    end
  ensure
    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
  end

  test "sensitive grants and individual payment settings work across screen sizes" do
    users(:alex).roles = [ roles(:platform_admin) ]
    log_in_as users(:alex)
    visit admin_trips_path
    find(".admin-nav summary", text: "Backend").click
    click_link "Sensitive Admins"
    assert_selector "h2", text: "Sensitive Admins"
    find("#user_id option[value='#{users(:alex).id}']", visible: :all).select_option
    click_button "Add Technical Admin"
    assert_selector ".technical-roster li", text: users(:alex).full_name
    find("#financial_user_id option[value='#{users(:sam).id}']", visible: :all).select_option
    click_button "Add Financial Admin"
    assert_selector ".financial-roster li", text: users(:sam).full_name
    visit admin_payment_settings_path
    click_link "Individual payment settings"
    find("#user_id option[value='#{users(:sam).id}']", visible: :all).select_option
    click_button "View settings"
    assert_selector ".technical-account", text: users(:sam).full_name
    choose "payment_provider_stripe"
    click_button "Save payment settings"
    assert_checked_field "payment_provider_stripe"
    assert_equal "stripe", users(:sam).reload.payment_provider
    [ 360, 760, 1440 ].each do |width|
      page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: width, height: 900, deviceScaleFactor: 1, mobile: width <= 760)
      [ admin_sensitive_admins_path, admin_individual_payment_settings_path(user_id: users(:sam).id) ].each do |path|
        visit path
        assert_selector "select#user_id"
        picker = find("select#user_id")
        if path == admin_sensitive_admins_path
          assert_selector ".sensitive-caution svg", count: 3
          assert_no_selector ".warning-status"
          save_screenshot(Rails.root.join("tmp/screenshots/sensitive-#{width}.png"))
          highest = find("#super_user_id")
          assert_in_delta(width > 760 ? 0.5 : 1, highest.evaluate_script("this.getBoundingClientRect().width / this.form.getBoundingClientRect().width"), 0.01)
          financial = find("#financial_user_id")
          assert_in_delta(width > 760 ? 0.5 : 1, financial.evaluate_script("this.getBoundingClientRect().width / this.form.getBoundingClientRect().width"), 0.01)
          warning = find("#financial .sensitive-caution p", text: /Only add people as a Financial Admin/)
          assert_operator warning.native.rect.y + warning.native.rect.height, :<=, financial.native.rect.y
          assert warning.evaluate_script("this.scrollWidth <= this.clientWidth")
          warning = find("#technical .sensitive-caution p", text: /Technical Admins manage very sensitive settings/)
          assert_operator warning.native.rect.y + warning.native.rect.height, :<=, picker.native.rect.y
          assert warning.evaluate_script("this.scrollWidth <= this.clientWidth")
        end
        ratio = picker.evaluate_script("this.getBoundingClientRect().width / this.form.getBoundingClientRect().width")
        expected = path == admin_sensitive_admins_path && width > 760 ? 0.5 : 1
        assert_in_delta expected, ratio, 0.01, "Picker width at #{width} on #{path}"
        assert page.evaluate_script("document.documentElement.scrollWidth <= innerWidth"), "Overflow at #{width} on #{path}"
      end
    end
    visit admin_sensitive_admins_path
    within(".financial-roster") { click_button "Remove" }
    within("dialog[open]") { click_button "Cancel" }
    assert users(:sam).reload.finance_admin?
    within(".financial-roster") { click_button "Remove" }
    within("dialog[open]") { click_button "Remove" }
    assert_text "No Financial Admins yet."
    assert_not users(:sam).reload.finance_admin?
  ensure
    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
  end
end

require "application_system_test_case"

class PublicHowTosTest < ApplicationSystemTestCase
  teardown { page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride") }

  test "admin publishes a public article and a visitor searches and opens its screenshot" do
    log_in_as users(:alex)
    visit admin_how_tos_path
    assert_link "New admin article", href: new_admin_how_to_path
    click_link "View public articles", href: admin_how_tos_path(section: "public")
    assert_link "View admin articles", href: admin_how_tos_path
    assert_link "New public article", href: new_admin_how_to_path(section: "public")
    check_widths
    click_link "New public article"
    assert_no_text "Permissions needed"
    assert_selector ".how-to-roles legend", text: "Applies to", exact_text: true
    check_widths
    fill_in "Article title", with: "Reset your password"
    check "Member", exact: true
    check "Non-member"
    fill_in "Instructions", with: "Choose **Forgot password?**"
    attach_file "Screenshot", Rails.root.join("test/fixtures/files/how_tos/site.png")
    first(:button, "Save article").click
    check_audiences
    assert_link "Save as PDF", href: download_admin_how_to_path(HowTo.public_guides.sole)
    assert_no_link "View article"
    click_button "Publish"
    assert_selector ".how-to-article > .actions a.button", text: "View article"
    check_widths
    within ".how-to-article > .actions" do
      assert_link "Back to all articles", href: admin_how_tos_path(section: "public")
      assert_button "Duplicate", exact: true
      assert_link "View article", href: how_to_path(HowTo.public_guides.sole)
      click_link "View article"
    end
    assert_selector "h1", text: "Reset your password"
    check_article_actions(editor: true)
    check_widths
    page.driver.browser.manage.delete_all_cookies
    visit how_tos_path
    assert_no_link "Manage public articles"
    check_widths
    fill_in "Search articles", with: "unmatched"
    assert_text "No articles match"
    fill_in "Search articles", with: "forgot"
    find_link("Reset your password").send_keys(:enter)
    assert_selector "h2", text: "Step 1"
    check_audiences
    check_article_actions(editor: false)
    check_widths
    find(".how-to-screenshot").send_keys(:enter)
    assert_selector "dialog[open] img"
    find(".how-to-close").send_keys(:escape)
    assert_no_selector "dialog[open]"
  end

  test "password reset illustrations use empty test forms" do
    token = users(:sam).generate_password_reset_token!
    forms = { login: new_session_path, request: new_password_reset_path, reset: edit_password_reset_path(token) }
    forms.each do |name, path|
      visit path
      panel = find(".auth-panel")
      assert_selector ".auth-panel input[type=submit]"
      assert_no_text token
      assert panel.all("input[type=email], input[type=password]").all? { |field| field.value.blank? }
      next unless ENV["CAPTURE_HOW_TO"] == "password_reset"

      directory = Rails.root.join("docs/how_tos/password_reset")
      directory.mkpath
      panel.native.save_screenshot(directory.join("#{name}.png").to_s)
    end
  end

  private

  def check_article_actions(editor:)
    %w[first-child last-child].each do |position|
      within "article > .actions:#{position}" do
        assert_link "Back to all articles", href: how_tos_path
        assert_link "Save as PDF", href: download_how_to_path(HowTo.public_guides.sole)
        if editor
          assert_link "Edit", exact: true, href: edit_admin_how_to_path(HowTo.public_guides.sole)
        else
          assert_no_link "Edit"
        end
      end
    end
  end

  def check_audiences
    assert_selector "#how-to-audience", exact_text: "Applies to"
    within "[aria-labelledby=how-to-audience]" do
      assert_checked_field "Member", disabled: true, exact: true
      assert_checked_field "Non-member", disabled: true
    end
  end

  def check_widths
    [ 320, 360, 760, 884, 1440 ].each do |width|
      page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride",
        width: width, height: 900, deviceScaleFactor: 1, mobile: width <= 760)
      assert_equal width, page.evaluate_script("innerWidth")
      assert_selector "h1", visible: :all, count: 1
      assert page.evaluate_script("document.documentElement.scrollWidth <= innerWidth"), "#{current_path} overflow at #{width}"
    end
  end
end

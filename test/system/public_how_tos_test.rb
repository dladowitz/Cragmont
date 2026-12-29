require "application_system_test_case"

class PublicHowTosTest < ApplicationSystemTestCase
  teardown { page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride") }

  test "admin publishes a public article and a visitor searches and opens its screenshot" do
    log_in_as users(:alex)
    visit admin_how_tos_path
    assert_link "New admin article", href: new_admin_how_to_path
    assert_no_link "View public articles"
    find(".admin-nav summary", text: "Support").click
    find(".admin-submenu summary").click
    click_link "Public Articles", href: admin_how_tos_path(section: "public")
    assert_no_link "View admin articles"
    assert_selector ".admin-nav a[aria-current=page]", text: "Public Articles", visible: :all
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
    assert_link "Download PDF", href: download_admin_how_to_path(HowTo.public_guides.sole)
    assert_no_link "View article"
    click_button "Publish"
    assert_selector ".how-to-article > .actions a.button", text: "View article"
    check_widths
    within ".how-to-article > .actions" do
      assert_link "Back to all articles", href: admin_how_tos_path(section: "public")
      assert_no_button "Duplicate", exact: true
      assert_no_button "Set to draft"
      assert_equal [ "Edit", "View article", "Download PDF", "Back to all articles" ], all("a").map(&:text)
      assert_link "View article", href: how_to_path(HowTo.public_guides.sole)
      click_link "View article"
    end
    assert_selector "h1", text: "Reset your password"
    check_article_actions
    check_widths
    assert_in_delta 54, find("article h1").native.css_value("font-size").to_f, 0.1
    visit how_tos_path
    assert_no_link "Manage public articles", visible: :all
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
    check_article_actions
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

  test "paired guides keep both sets of unsaved steps and screenshots and show one searchable result" do
    log_in_as users(:alex)
    visit new_admin_how_to_path(section: "public")
    assert_selector "#guide-version-note.warning-status", text: "Desktop and Mobile have separate step instructions and screenshots."
    fill_in "Article title", with: "Find the trail"
    check "Member", exact: true
    fill_in "Instructions", with: "Click the map"
    attach_file "Screenshot", file_fixture("how_tos/site.png")
    click_button "Mobile"
    click_button "Add step"
    fill_in "Instructions", with: "Tap the compass"
    attach_file "Screenshot", file_fixture("how_tos/yes.png")
    assert_phone_frame
    click_button "Desktop"
    assert_field "Instructions", with: "Click the map"
    assert_selector ".how-to-screenshot img"
    first(:button, "Save article").click
    assert_button "Publish"
    article = HowTo.public_guides.sole
    assert_equal 2, article.images.count
    assert_equal 0, article.images.where.not(png: nil).count
    assert_text "Click the map"
    click_button "Mobile"
    assert_text "Tap the compass"
    assert_no_text "Click the map"
    assert_phone_frame
    click_link "Edit", exact: true
    assert_field "Article title"
    click_button "Mobile"
    assert_selector "#guide-version-note.warning-status", text: "If a change applies to both, update each version before saving."
    assert_field "Instructions", with: "Tap the compass"
    fill_in "Instructions", with: "Tap the ridge"
    first(:button, "Save article").click
    assert_current_path preview_admin_how_to_path(article)
    click_button "Publish"
    assert_link "View article"
    page.driver.browser.manage.delete_all_cookies
    visit how_tos_path(q: "ridge")
    assert_link "Find the trail", count: 1
    click_link "Find the trail"
    assert_text "Click the map"
    page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: 320, height: 800, deviceScaleFactor: 1, mobile: true)
    page.refresh
    assert_text "Tap the ridge"
    assert_no_selector "#guide-version-note", visible: :all
    assert_link "Download PDF", href: download_how_to_path(article, device: "mobile"), count: 2
    assert_phone_frame
    assert find(".how-to-mobile-step .how-to-screenshot img").evaluate_script("this.naturalWidth > 0")
    assert page.evaluate_script("document.documentElement.scrollWidth <= innerWidth")
    find_button("Desktop").send_keys(:enter)
    assert_text "Click the map"
    assert_no_text "Tap the ridge"
  end

  test "mobile search links share one size while article headings and desktop links fit one line" do
    title = "Mark a Campsite I Reserved as Reimbursed"
    guide = HowTo.new(public_guide: true)
    guide.save_content!(title: title, permissions: [ "Member" ], version: 0, steps: [ { text: "Start" } ])
    guide.publish!(version: guide.lock_version)
    short = HowTo.new(public_guide: true)
    short.save_content!(title: "Reserved sites", permissions: [ "Member" ], version: 0, steps: [ { text: "Start" } ])
    short.publish!(version: short.lock_version)
    visit how_tos_path
    fill_in "Search articles", with: "Reserved"
    assert_current_path how_tos_path(q: "Reserved")
    assert_selector "h1.page-title-with-icon svg"
    [ "article h2 a", "article h1 span" ].each do |selector|
      [ 320, 360, 390, 430, 600, 601, 760, 768, 1024, 1440 ].each do |width|
        page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride",
          width: width, height: 900, deviceScaleFactor: 1, mobile: width <= 760)
        heading = find(selector, exact_text: title)
        lines = heading.evaluate_async_script(<<~JS)
          const done = arguments[0]
          document.fonts.ready.then(() => requestAnimationFrame(() =>
            requestAnimationFrame(() => done(this.getClientRects().length))))
        JS
        if selector.end_with?(" a") && width <= 760
          assert_equal find_link("Reserved sites").native.css_value("font-size"), heading.native.css_value("font-size")
          assert_equal 2, lines if width == 360
          assert_operator lines, :<=, 2, "Search link at #{width}px"
        else
          assert_equal 1, lines, "Heading at #{width}px"
        end
        assert page.evaluate_script("document.documentElement.scrollWidth <= innerWidth")
      end
      find_link(title).send_keys(:enter) if selector.end_with?(" a")
    end
    assert_no_selector "article h1 svg", visible: :all
    page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride",
      width: 320, height: 900, deviceScaleFactor: 1, mobile: true)
    page.execute_script("document.documentElement.style.fontSize = '200%'")
    heading = find("article h1 span", exact_text: title)
    assert_operator heading.native.css_value("font-size").to_f, :>=, 26
    assert_operator heading.evaluate_script("this.getClientRects().length"), :>, 1
    assert heading.evaluate_script("this.parentNode.scrollWidth <= this.parentNode.clientWidth")
  end

  private

  def assert_phone_frame
    frame = find(".how-to-mobile-step .how-to-screenshot")
    assert_selector ".how-to-mobile-step .guide-phone-status[aria-hidden=true]", text: "9:41"
    width, height = frame.evaluate_script("[this.getBoundingClientRect().width, this.getBoundingClientRect().height]")
    assert_in_delta width * 150.0 / 71.9, height, 0.1
    assert_equal "contain", frame.find("img").evaluate_script("getComputedStyle(this).objectFit")
  end

  def check_article_actions
    %w[first-child last-child].each do |position|
      within "article > .actions:#{position}" do
        assert_link "All articles", href: how_tos_path
        assert_link "Download PDF", href: download_how_to_path(HowTo.public_guides.sole)
        assert_no_link "Edit", exact: true, visible: :all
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
      if current_path == how_tos_path
        title = find("h1.page-title-with-icon span", exact_text: "How-To Articles")
        icon = find("h1 svg[aria-hidden=true]").native.rect
        assert_in_delta title.native.css_value("line-height").to_f, title.native.rect.height, 1
        assert_in_delta icon.y + icon.height / 2, title.native.rect.y + title.native.rect.height / 2, 2
      end
      assert page.evaluate_script("document.documentElement.scrollWidth <= innerWidth"), "#{current_path} overflow at #{width}"
    end
  end
end

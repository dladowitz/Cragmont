require "application_system_test_case"

class PublicNavigationTest < ApplicationSystemTestCase
  teardown do
    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
  end

  test "email group link appears once in the right menu for each sign-in state" do
    [ false, true ].each do |signed_in|
      resize(1440)
      log_in_as(users(:sam)) if signed_in
      [ 320, 390, 760, 761, 820, 966, 1024, 1151, 1440 ].each do |width|
        resize(width)
        visit root_path
        find("label.public-nav-toggle").click if width <= 760
        assert_selector ".public-nav a[href='#{join_the_list_path}']", count: 1, visible: :all
        group = find(".public-nav summary", exact_text: "Community")
        assert group.evaluate_script("this.parentElement.previousElementSibling.querySelector('summary').textContent.trim() === 'Trips'")
        if width > 760
          tops = all(".public-nav summary").map { |item| item.native.rect.y }
          assert_in_delta tops.min, tops.max, 2, "Navigation wrapped at #{width}"
        end
        group.send_keys(:enter)
        page.send_keys(:tab)
        link = find(".public-nav details[open] a:first-child:focus", exact_text: "Join the email group")
        assert_equal join_the_list_path, URI(link[:href]).path
        assert link.evaluate_script("this.getBoundingClientRect().right <= innerWidth")
        link.send_keys(:enter)
        assert_current_path join_the_list_path
        assert_link "Open the form in a new tab"
        all(".email-group-page :is(.club-panel, .club-form)", count: 2).each do |element|
          assert_equal "0px", element.native.css_value("border-width")
          assert_equal "none", element.native.css_value("box-shadow")
        end
        frame = find("iframe.club-form").native.rect
        fallback = find(".email-group-fallback").native.rect
        assert_operator frame.y - fallback.y - fallback.height, :<=, 12
        if width <= 760
          assert_equal 0, frame.x
          assert_equal width, frame.width
          assert_equal "0px", find("iframe.club-form").native.css_value("border-radius")
          assert_operator fallback.x, :>=, 16
        end
        assert_operator frame.height, :>=, { 320 => 2350, 390 => 2160, 761 => 1880 }.fetch(width, 1850)
        assert page.evaluate_script("document.documentElement.scrollWidth <= innerWidth")
      end
    end
  end

  test "Community returns visitors to the WhatsApp invite after login on phones and desktop" do
    url = "https://chat.whatsapp.com/example?mode=gi_t"
    links = SiteSetting::WHATSAPP_SUBGROUPS.keys.index_with { |key| "https://chat.whatsapp.com/test_#{key}?mode=gi_t" }
    SiteSetting.current.update!(whatsapp_subgroup_invites: links)
    File.open(file_fixture("how_tos/site.png")) do |io|
      SiteSetting.current.whatsapp_qr.attach(io: io, filename: "club.png", content_type: "image/png",
        metadata: { custom: { invite_url: url } })
    end
    [ 320, 390, 761, 1440 ].each do |width|
      resize(width)
      visit root_path
      find("label.public-nav-toggle").click if width <= 760
      find(".public-nav summary", exact_text: "Community").click
      click_link "Join WhatsApp"
      assert_current_path join_whatsapp_path
      assert_no_selector "main img, main a[href*='whatsapp.com']"
      click_link "Log in to see the invite"
      fill_in "Email", with: users(:sam).email
      fill_in "Password", with: "password"
      click_button "Log in", exact: true
      assert_current_path join_whatsapp_path
      invite = find_link("Join CCC General Community", href: url, exact: true)
      assert invite.evaluate_script("this.scrollWidth <= this.clientWidth && this.scrollHeight <= this.clientHeight")
      SiteSetting::WHATSAPP_SUBGROUPS.each do |key, label|
        assert_operator find_link(label, href: links.fetch(key)).native.rect.height, :>=, 44
      end
      assert find(".whatsapp-page h1").evaluate_script(<<~JS), "WhatsApp title at #{width}px"
        (() => {
          const icon = this.querySelector("svg").getBoundingClientRect()
          const text = this.querySelector("span").getBoundingClientRect()
          return icon.right < text.left && Math.abs(icon.y + icon.height / 2 - text.y - text.height / 2) < 2 &&
            Math.abs(icon.width - parseFloat(getComputedStyle(this).fontSize)) < 1
        })()
      JS
      assert_selector "main img[src='#{whatsapp_qr_path}']"
      assert page.evaluate_script("document.documentElement.scrollWidth <= innerWidth")
      page.driver.browser.manage.delete_all_cookies
    end
  end

  test "mobile group order matches tab order and the Trips links keep their destinations" do
    user = users(:sam)
    log_in_as(user)
    [ 320, 360, 760 ].each do |width|
      resize(width)
      visit profile_path
      assert_no_link "Admin", href: admin_root_path
      find("#public-nav-toggle", visible: :all).send_keys(:space)
      expected = [ "Trips", "Community", "Club", "Help", user.full_name ]
      assert_selector ".public-nav > details:first-of-type summary", exact_text: "Trips"
      items = all(".public-nav > a, .public-nav > details > summary, .public-nav > form button", count: expected.size)
      assert_equal expected, items.map(&:text)
      assert_equal expected, items.sort_by { |item| item.native.rect.y }.map(&:text)
      expected.each do |label|
        page.send_keys(:tab)
        assert_selector ".public-nav :focus-visible", exact_text: label
      end
      find(".account-nav > summary").send_keys(:enter)
      find(".my-trips-nav summary").send_keys(:enter)
      assert_link "Trips and transactions", href: my_trips_path
      assert_no_link "Coordinated trips", href: coordinated_my_trips_path
      find(".public-nav summary", exact_text: "Trips").send_keys(:enter)
      assert_equal [ "Upcoming trips", "Past Trips", "Trip Reports" ], all(".public-nav details[open] a", count: 3).map(&:text)
      assert_link "Past Trips", href: past_trips_path
      assert_link "Trip Reports", href: trip_reports_path
      assert find(".public-nav").evaluate_script("this.scrollWidth <= this.clientWidth")
      page.send_keys(:tab)
      assert_selector ".public-nav a:focus[href='#{trips_path}']", exact_text: "Upcoming trips"
      page.send_keys(:enter)
      assert_current_path trips_path
      assert_upcoming_title(".trips-mobile-hero-title")
    end
  end

  test "the last mobile group opens Profile and securely logs out by touch or keyboard" do
    user = users(:sam)
    [ 320, 390 ].each do |width|
      resize(1440)
      log_in_as(user)
      resize(width)
      visit trips_path
      [ "Profile", "Log out" ].each do |action|
        find("label.public-nav-toggle").click
        name = find(".public-nav > .account-nav:last-child summary", exact_text: user.full_name)
        assert_no_selector ".public-nav > a, .public-nav > form"
        width == 320 ? name.click : name.send_keys(:enter)
        assert_equal [ "Profile", "Log out" ], all(".account-nav a, .account-nav button", count: 2).map(&:text)
        assert_link "Profile", href: profile_path
        assert_selector ".account-nav form[action='#{session_path}'][method=post] input[name=_method][value=delete]", visible: :all
        if width == 320
          find(".account-nav a, .account-nav button", exact_text: action).click
        else
          page.send_keys(:tab)
          assert_selector ".account-nav a:focus-visible", exact_text: "Profile"
          if action == "Log out"
            [ "My Trips", "My Finances" ].each do |label|
              page.send_keys(:tab)
              assert_selector ".account-nav summary:focus-visible", exact_text: label
            end
            page.send_keys(:tab)
            assert_selector ".account-nav button:focus-visible", exact_text: "Log out"
          end
          page.send_keys(:enter)
        end
        assert_current_path(action == "Profile" ? profile_path : root_path)
      end
      find("label.public-nav-toggle").click
      assert_link "Log in", href: new_session_path
      assert_no_link "Profile"
      assert_no_button "Log out"
    end
  end

  [ nil, :sam, :alex ].each do |identity|
    test "mobile Home is beside the brand or Admin for #{identity || 'visitors'}" do
      log_in_as(users(identity)) if identity
      [ 320, 344, 360, 361, 374, 375, 390, 760, 761, 1440 ].each do |width|
        resize(width)
        visit trips_path
        assert_two_line_brand
        assert_no_selector ".public-nav a", exact_text: "Home", visible: :all
        if width > 760
          assert_no_selector ".public-header .public-nav-home"
          next
        end

        assert_no_selector ".public-nav"
        home = find(".public-brand > a.public-nav-home[href='#{root_path}']", exact_text: "Home")
        brand = find(".public-brand .site-name")
        menu = find(".public-nav-toggle")
        controls = [ brand ]
        if identity == :alex
          admin = find_link("Admin", href: admin_root_path)
          controls << admin
          %w[color font-size font-weight text-shadow padding].each do |property|
            assert_equal admin.native.css_value(property), home.native.css_value(property)
          end
        else
          assert_no_selector ".public-admin-link", visible: :all
        end
        controls.push(home, menu)
        controls.each_cons(2) do |left, right|
          assert_operator left.native.rect.x + left.native.rect.width + 8, :<=, right.native.rect.x, "Tight header at #{width}px"
          assert_in_delta left.native.rect.y + left.native.rect.height / 2, right.native.rect.y + right.native.rect.height / 2, 1
        end
        assert_operator home.native.rect.height, :>=, 44
        assert_operator home.native.rect.width, :>=, 44
        assert page.evaluate_script("document.documentElement.scrollWidth <= innerWidth")
        if width == 360
          controls[-3].send_keys(:tab)
          assert_selector ".public-nav-home:focus-visible"
          page.send_keys(:enter)
        else
          home.click
        end
        assert_current_path root_path
        assert_selector ".home-hero"
        assert_no_selector ".public-header .public-nav-home", visible: :all
        assert_two_line_brand
      end
    end
  end

  test "compact admin header pairs Home with Menu and links to the public homepage" do
    log_in_as(users(:alex))
    [ 320, 344, 360, 361, 380, 381, 390, 480, 481, 760, 980, 981, 1440 ].each do |width|
      resize(width)
      visit admin_trip_reports_path
      assert_two_line_brand
      assert_no_selector ".public-header"
      assert_no_selector ".admin-header a", exact_text: "Public View", visible: :all
      if width > 980
        assert_selector ".admin-nav > a.admin-public-link[href='#{root_path}']", exact_text: "Home", count: 1
        assert_no_selector ".admin-nav-shell > a.admin-public-link"
        next
      end

      brand = find(".admin-brand .site-name")
      assert_selector ".admin-mode-label", exact_text: "Admin dashboard"
      home = find(".admin-nav-shell > a.admin-public-link[href='#{root_path}']", exact_text: "Home")
      menu = find(".admin-nav-toggle")
      assert_selector ".admin-header a", exact_text: "Home", count: 1, visible: :all
      %w[font-size font-weight color background-color border-radius border padding].each do |property|
        assert_equal menu.native.css_value(property), home.native.css_value(property), "#{property} at #{width}px"
      end
      assert_operator home.native.rect.height, :>=, 44
      assert_operator home.native.rect.width, :>=, 44
      assert_in_delta home.native.rect.width, menu.native.rect.width, 0.5
      assert_in_delta home.native.rect.height, menu.native.rect.height, 0.5
      assert_in_delta home.native.rect.y, menu.native.rect.y, 0.5
      assert_in_delta 8, menu.native.rect.x - home.native.rect.x - home.native.rect.width, 1
      logo_group = find(".admin-brand").native.rect
      assert_operator logo_group.x + logo_group.width, :<, home.native.rect.x, "Admin collision at #{width}px"
      assert find(".admin-header").evaluate_script("this.scrollWidth <= this.clientWidth")
      menu.click
      assert_no_selector ".admin-nav a", exact_text: "Home", visible: :all
      assert_selector ".admin-header a", exact_text: "Home", count: 1
      menu.click
      if width == 360
        brand.send_keys(:tab)
        assert_selector ".admin-public-link:focus-visible"
        page.send_keys(:enter)
      else
        home.click
      end
      assert_current_path root_path
      assert_selector ".home-hero"
    end
  end

  test "compact admin submenus use the public mobile link treatment and retain active and focus cues" do
    log_in_as(users(:alex))
    visit admin_trip_reports_path
    [ 320, 390, 760, 980, 981, 1440 ].each do |width|
      resize(width)
      compact = width <= 980
      find(".admin-nav-toggle").click if compact
      headings = all(".admin-nav summary", minimum: 3)
      headings.each do |heading|
        heading.send_keys(:enter)
        page.send_keys(:tab)
        assert_selector ".admin-nav details[open] a:focus-visible"
        links = all(".admin-nav details[open] a", minimum: 1)
        assert_equal "solid", links.first.native.css_value("outline-style")
        links.each do |link|
          if compact
            assert link.evaluate_script(<<~JS), "Compact admin link at #{width}px: #{link.text}"
              (() => {
                const style = getComputedStyle(this)
                return style.borderWidth === "0px" && style.backgroundColor === "rgb(239, 239, 239)" &&
                  (this.matches(":focus-visible") || style.outlineStyle === "none") &&
                  this.getBoundingClientRect().height >= 44 && this.scrollWidth <= this.clientWidth
              })()
            JS
          else
            assert_equal "rgba(0, 0, 0, 0)", link.native.css_value("background-color")
          end
        end
        if heading.text == "Trips"
          assert_equal "underline", find(".admin-nav a[aria-current=page]").native.css_value("text-decoration-line")
        end
        page.send_keys(:escape)
        assert_selector ".admin-nav summary:focus", exact_text: heading.text
      end
      find(".admin-nav-toggle").click if compact
    end
  end

  test "only mobile submenu items have gray backgrounds and retain keyboard focus and current state" do
    user = users(:alex)
    log_in_as(user)
    [ 320, 360, 760, 761, 1440 ].each do |width|
      resize(width)
      visit my_trips_path
      mobile = width <= 760
      find("label.public-nav-toggle").click if mobile
      labels = [ "Trips", "Community", "Club", "Resources", "Help", user.full_name, "My Trips", "My Finances" ]
      labels.each do |label|
        parent = { "Resources" => "Club", "My Trips" => user.full_name, "My Finances" => user.full_name }[label]
        find(".public-nav > details > summary", exact_text: parent).send_keys(:enter) if parent
        heading = find(".public-nav summary", exact_text: label)
        heading.send_keys(:enter)
        page.send_keys(:tab)
        assert_selector ".public-nav details[open] a:focus-visible"
        items = heading.find(:xpath, "..").all("a, .nav-button", minimum: 2)
        if label == "Resources"
          assert_equal [ "Training", "Vendors", "News", "Upcoming Events" ], items.map(&:text)
          assert_equal Resource::CATEGORIES.keys.map { |slug| resource_category_path(slug) },
            items.map { |item| URI(item[:href]).path }
        elsif label == "Help"
          assert_equal [ "How-To Articles", "Get Help" ], items.map(&:text)
          assert_equal [ how_tos_path, new_help_request_path ], items.map { |item| URI(item[:href]).path }
          assert_selector ".public-nav a:focus-visible[href='#{how_tos_path}']", exact_text: "How-To Articles"
        end
        assert_equal "solid", items.first.native.css_value("outline-style")
        items.each do |item|
          unless mobile
            assert_equal "0px", item.native.css_value("border-left-width")
            assert_equal "rgba(0, 0, 0, 0)", item.native.css_value("background-color")
            next
          end
          assert item.evaluate_script(<<~JS), "Submenu item at #{width}px in #{label}"
            (() => {
              const style = getComputedStyle(this)
              return style.borderWidth === "0px" && style.backgroundColor === "rgb(239, 239, 239)" &&
                (this.matches(":focus-visible") || style.outlineStyle === "none") &&
                this.getBoundingClientRect().height >= 44 && this.scrollWidth <= this.clientWidth
            })()
          JS
        end
        if label == "My Trips"
          assert_equal "underline", find(".my-trips-nav a[aria-current=page]").native.css_value("text-decoration-line")
        end
        assert find(".public-nav").evaluate_script("this.scrollWidth <= this.clientWidth") if mobile
        page.send_keys(:escape)
        assert_selector ".public-nav summary:focus", exact_text: label
        if parent
          page.send_keys(:escape)
          assert_selector ".public-nav > details > summary:focus", exact_text: parent
        end
      end
    end
  end

  test "desktop labels and admin access survive switching between menu layouts" do
    user = users(:alex)
    log_in_as(user)
    visit trips_path
    [ 1440, 761 ].each do |width|
      resize(360)
      find("label.public-nav-toggle").click unless find("#public-nav-toggle", visible: :all).checked?
      assert_selector ".public-nav > details:first-of-type summary", exact_text: "Trips"
      assert_selector "a.public-admin-link[href='#{admin_root_path}']", exact_text: "Admin"
      find(".public-nav summary", exact_text: "Trips").send_keys(:enter)
      find(".public-nav a", exact_text: "Upcoming trips").send_keys(:escape)
      assert_selector ".public-nav summary:focus", exact_text: "Trips"
      page.send_keys(:escape)
      assert_selector "#public-nav-toggle:focus:not(:checked)", visible: :all
      resize(width)
      assert_selector ".public-nav > details:first-of-type summary", exact_text: "Trips"
      assert_equal [ "Trips", "Community", "Club", "Help", user.full_name ],
        all(".public-nav > details > summary", count: 5).map(&:text)
      assert_selector "a.public-admin-link[href='#{admin_root_path}']", exact_text: "Admin dashboard"
      find(".account-nav > summary").click
      assert_selector ".account-nav a[href='#{profile_path}']", count: 1
      assert_selector ".account-nav form[action='#{session_path}'] button", exact_text: "Log out", count: 1
      find(".public-nav summary", exact_text: "Trips").click
      assert_link "Upcoming trips", href: trips_path, exact: true
      find(".public-nav summary", exact_text: "Trips").click
      assert_upcoming_title("main h1")
    end
  end

  test "signed out visitors see only public groups and account actions" do
    [ 320, 1440 ].each do |width|
      resize(width)
      visit trips_path
      assert_upcoming_title(width <= 760 ? ".trips-mobile-hero-title" : "main h1")
      find("label.public-nav-toggle").click if width <= 760
      assert_equal [ "Trips", "Community", "Club", "Help" ], all(".public-nav > details > summary", count: 4).map(&:text)
      assert_link "Log in", href: new_session_path
      assert_link "Signup", href: new_registration_path
      find(".public-nav summary", exact_text: "Help").click
      assert_link "How-To Articles", href: how_tos_path
      assert_link "Get Help", href: new_help_request_path
      find(".public-nav summary", exact_text: "Trips").click
      assert_link "Upcoming trips", href: trips_path, exact: true
    end
  end

  test "home copy moves down on phones and the larger View trips action stays visible" do
    visit root_path
    [ [ 320, 480 ], [ 320, 568 ], [ 360, 640 ], [ 390, 844 ], [ 430, 932 ], [ 430, 1060 ],
      [ 540, 900 ], [ 600, 960 ], [ 760, 1024 ], [ 820, 1180 ], [ 1440, 1080 ] ].each do |width, height|
      resize(width, height)
      header = find(".public-header").native.rect
      headline = find(".home-hero h1").native.rect
      link = find_link("View trips", href: trips_path)
      button = link.native.rect
      assert_in_delta 20, link.native.css_value("font-size").to_f, 0.01
      assert_in_delta 12.5, link.native.css_value("padding-top").to_f, 0.01
      assert_in_delta 25, link.native.css_value("padding-left").to_f, 0.01
      assert_in_delta (width <= 760 ? 57.5 : 62.5), button.height, 0.5
      assert_operator button.x + button.width, :<=, width
      caption = find(".home-hero-caption").native.rect
      if width <= 760
        clearance = headline.y - header.y - header.height
        assert_operator clearance, :>=, 22
        if height >= 568
          expected = width <= 540 ? 24 + height * 0.1 : 24
          assert_in_delta expected, clearance, 2, "Header clearance at #{width}x#{height}"
        end
        assert_operator button.y + button.height, :<=, height
      else
        hero = find(".home-hero").native.rect
        copy = find(".home-hero-copy").native.rect
        assert_in_delta hero.y + hero.height / 2, copy.y + copy.height / 2, 1
      end
      assert_operator button.y + button.height, :<, caption.y
      assert page.evaluate_script("document.documentElement.scrollWidth <= innerWidth")
    end
  end

  private

  def assert_two_line_brand
    brand = find(".site-name")
    top = brand.find("span")
    bottom = brand.find("small")
    assert_operator bottom.native.rect.y, :>, top.native.rect.y
    [ top, bottom ].each do |line|
      assert_in_delta line.native.css_value("line-height").to_f, line.native.rect.height, 1, line.text
    end
  end

  def resize(width, height = 800)
    page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: width, height: height,
      deviceScaleFactor: 1, mobile: width <= 760)
  end

  def assert_upcoming_title(selector)
    assert_title "Upcoming trips", exact: true
    assert_selector "h1", count: 1, visible: :all
    title = find("#{selector}.page-title-with-icon", exact_text: "Upcoming trips")
    icon = title.find("svg.trip-type-icon[data-trip-type=camping][aria-hidden=true][focusable=false]").native.rect
    text = title.find("span").native.rect
    assert_in_delta title.native.css_value("font-size").to_f, icon.width, 1
    assert_in_delta text.y + text.height / 2, icon.y + icon.height / 2, 1
    assert_operator icon.x + icon.width, :<=, text.x
    assert page.evaluate_script("document.documentElement.scrollWidth <= innerWidth")
  end
end

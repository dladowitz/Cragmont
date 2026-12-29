require "application_system_test_case"

class HowTosTest < ApplicationSystemTestCase
  teardown { page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride") }

  test "write, illustrate, preview and publish from the admin menu" do
    log_in_as users(:alex)
    visit admin_trips_path
    find(".admin-nav summary", text: "Support").click
    find(".admin-submenu summary").click
    click_link "Admin Articles"
    assert_field "Search articles and drafts"
    check_widths
    click_link "New admin article"
    assert_field "Article title"
    assert_selector "form.admin-form .form-actions", count: 2
    assert_link "Cancel", href: admin_how_tos_path, count: 2
    all(:button, "Save article", count: 2).each do |button|
      button.click
      assert_current_path new_admin_how_to_path
      assert page.evaluate_script("document.activeElement === document.querySelector('#how_to_title')")
    end
    check_widths
    fill_in "Article title", with: "Route notes " * 6
    assert_selector ".how-to-roles input[type=checkbox]", count: HowTo::ROLES.size
    assert_no_selector ".how-to-roles textarea, .how-to-roles input[type=text]"
    HowTo::ROLES.each { |role| assert_unchecked_field role }
    assert_unchecked_field "Campsite coordinator"
    check "Trip admin"
    check "Campsite coordinator"
    fill_in "Instructions", with: "Choose a route"
    attach_file "Screenshot", Rails.root.join("test/fixtures/files/how_tos/no.png")
    assert_equal "no.png", find_field("Screenshot").evaluate_script("this.files[0].name")
    assert_selector ".how-to-step img"
    assert_equal [ "24px", "24px" ], find_button("Add step").evaluate_script("[getComputedStyle(this).marginTop, getComputedStyle(this).marginBottom]")
    assert_equal "1px", all(".admin-form .form-actions", count: 2).last.evaluate_script("getComputedStyle(this).borderTopWidth")
    click_button "Add step"
    within(".how-to-step:last-child") do
      fill_in "Instructions", with: "Check access"
      page.execute_script(<<~JS)
        const clipboard = new DataTransfer()
        clipboard.items.add(document.querySelector("input[type=file]").files[0])
        document.querySelector(".how-to-step:last-child textarea").dispatchEvent(
          new ClipboardEvent("paste", { clipboardData: clipboard, bubbles: true })
        )
      JS
      assert_selector "img"
      click_button "Move step up"
    end
    [ 360, 760, 1440 ].each do |width|
      set_width(width)
      assert_screenshot_gap(2)
      assert page.evaluate_script("document.documentElement.scrollWidth <= innerWidth")
      within(".how-to-step:first-child") { click_button "Move step down" }
      assert_equal "Choose a route", first(".how-to-step textarea").value
      within(".how-to-step:last-child") { click_button "Move step up" }
      assert_equal "Check access", first(".how-to-step textarea").value
    end
    all(:button, "Save article", count: 2).last.click
    assert_button "Publish"
    assert_selector ".admin-nav a[aria-current=location]", text: "Admin Articles", visible: :all
    check_read_only_roles
    assert_selector ".how-to-step img", count: 2
    assert_equal "Check access", first(".how-to-step p").text
    check_widths
    click_button "Publish"
    assert_selector ".how-to-article .status", text: "PUBLISHED"
    assert_no_button "Set to draft"
    assert_type ".how-to-article .status", "14.4px", "600"
    check_read_only_roles
    [ 360, 760, 1440 ].each do |width|
      set_width(width)
      title = find(".how-to-article h2")
      edit = find_link("Edit", exact: true)
      permissions = find("h3", text: "Permissions needed")
      back = find_link("Back to all articles", href: admin_how_tos_path)
      # Measure both gaps in one layout frame so a resize cannot split the readings.
      gaps = page.evaluate_script(<<~JS, title, edit, permissions, back)
        ((title, edit, permissions, back) => [
          edit.getBoundingClientRect().top - title.getBoundingClientRect().bottom,
          permissions.getBoundingClientRect().top - back.getBoundingClientRect().bottom
        ])(...arguments)
      JS
      assert_in_delta 8, gaps.first, 1
      assert_in_delta 24, gaps.last, 1
    end
    assert_selector ".how-to-step img"
    assert_selector ".how-to-step img" do |image|
      image.evaluate_script("this.naturalWidth > 0")
    end
  end

  test "step removal confirms the current number and preserves other unsaved steps" do
    log_in_as users(:alex)
    visit new_admin_how_to_path
    fill_in "Article title", with: "Work in progress"
    fill_in "Instructions", with: "Keep this"
    attach_file "Screenshot", Rails.root.join("test/fixtures/files/how_tos/no.png")
    [ 360, 760, 1440 ].each do |width|
      set_width(width)
      click_button "Add step"
      within(".how-to-step:last-child") do
        click_button "Remove step"
      end
      within("#how-to-remove-step[open]") do
        assert_selector "h2", exact_text: "Remove step 2?"
        click_button "Cancel"
      end
      within(".how-to-step:last-child") do
        fill_in "Instructions", with: "## **Remove this**\nSecond line"
        click_button "Move step up"
      end
      row = first(".how-to-step-actions").native.rect
      remove = first(".how-to-step-actions > .button").native.rect
      moves = first(".how-to-step-actions > .actions").native.rect
      assert_in_delta row.x, moves.x, 1
      assert_in_delta row.x + row.width, remove.x + remove.width, 1
      assert remove.y >= moves.y + moves.height + 8 || remove.x >= moves.x + moves.width + 10
      [ :cancel, :escape, :confirm ].each do |choice|
        title = choice == :cancel ? "Add a participant to a trip and choose whether to waive the fee" : "Edited <b>title</b>"
        fill_in "Article title", with: title
        within(".how-to-step:first-child") { click_button "Remove step" }
        within("#how-to-remove-step[open]") do
          assert_selector "h2", exact_text: "Remove step 1?"
          assert_selector "h2 + #remove-step-details"
          assert_no_text title
          assert_no_text "Second line"
          assert_type "#remove-step-title", "24px", "600"
          padding = find(".confirmation-modal-content").evaluate_script("getComputedStyle(this).padding")
          assert_equal (width <= 760 ? "32px" : "40px 48px"), padding
          assert_selector "button.danger", text: "Remove step"
          assert_selector "button.secondary:focus", text: "Cancel"
          assert page.evaluate_script("document.querySelector('dialog[open]').getBoundingClientRect().right <= innerWidth")
          case choice
          when :cancel then click_button "Cancel"
          when :escape then find_button("Cancel").send_keys(:escape)
          when :confirm then click_button "Remove step"
          end
        end
        assert_no_selector "#how-to-remove-step[open]"
        assert_field "Article title", with: title
        assert_field "Instructions", with: "Keep this"
        assert_selector ".how-to-screenshot img"
        if choice == :confirm
          assert_selector ".how-to-step", count: 1
          assert_selector "textarea:focus"
          assert_button "Remove step", disabled: true
        else
          assert_includes first(".how-to-step textarea").value, "Remove this"
          assert_selector ".how-to-step button:focus", text: "Remove step"
        end
      end
    end
  end

  test "draft preview has no duplicate or set to draft action" do
    log_in_as users(:alex)
    original = HowTo.new
    original.save_content!(title: "Camp setup", permissions: [], version: 0, steps: [ { text: "Pitch tent" } ])
    visit preview_admin_how_to_path(original)
    click_link "Back to all articles"
    assert_current_path admin_how_tos_path
    click_link "Camp setup"
    set_width(360)
    assert_link "Download PDF"
    assert_no_button "Duplicate"
    assert_no_button "Set to draft"
  end

  test "How-To stays active in the shared admin menu" do
    log_in_as users(:alex)
    visit admin_how_tos_path
    [ 1440, 1221, 1151, 1024, 981, 980, 760, 360 ].each do |width|
      set_width(width)
      assert_selector ".admin-brand .admin-mode-label", exact_text: "Admin dashboard"
      mobile = width <= 980
      find(".admin-nav-toggle").click if mobile
      assert_selector ".admin-nav a[aria-current=page]", text: "Admin Articles", visible: :all
      assert_selector ".admin-nav summary", text: "Club"
      assert_link "Home"
      assert_button "Log out"
      assert page.evaluate_script("document.documentElement.scrollWidth <= innerWidth"), "Overflow at #{width}"
      unless mobile
        assert_equal 1, all(".admin-nav a, .admin-nav button, .admin-nav summary").map { |item| item.native.rect.y }.uniq.size
      end
      find(".admin-nav summary", text: "Trips").click
      assert_link "Trip Reports", href: admin_trip_reports_path
      find(".admin-nav summary", text: "Trips").send_keys(:escape)
      find(".admin-nav summary", text: "Club").click
      assert_link "Users", href: admin_users_path
      [ "Page Copy", "Partners", "Campgrounds" ].each { |label| assert_link label }
      find(".admin-nav summary", text: "Club").send_keys(:escape)
      find(".admin-nav-toggle").click if mobile
    end
  end

  test "typing searches drafts and published text without moving the caret" do
    article = HowTo.new
    article.save_content!(title: "Camping", permissions: [ "Trip admin" ], version: 0, steps: [ { text: "Tent poles" } ])
    article.publish!(version: article.lock_version)
    article.save_content!(title: "Camping", permissions: [ "Trip admin" ], version: article.lock_version,
      steps: [ { text: "Sleeping bags" } ])
    HowTo.new.save_content!(title: "Day trip", permissions: [ "Campsite coordinator" ], version: 0, steps: [ { text: "Hike" } ])
    log_in_as users(:alex)
    visit admin_how_tos_path

    [ 1440, 760, 360 ].each do |width|
      set_width(width)
      query = find_field("Search articles and drafts")
      query.set("  BAGS  ")
      assert_no_link "Day trip"
      assert_link "Camping", href: admin_how_to_path(article)
      query.set("sleeping")
      query.send_keys(:left, :left, "x")
      assert_text "No articles match."
      assert_equal [ true, 7 ], query.evaluate_script("[this === document.activeElement, this.selectionStart]")
      query.send_keys(:backspace)
      assert_link "Camping"
      assert_no_link "Day trip"
      query.set("missing")
      query.set("Hike")
      assert_link "Day trip"
      assert_no_link "Camping"
      query.set("")
      assert_link "Camping"
      assert_link "Day trip"
      assert_selector "article a", text: "Edit", count: 2
      assert_no_link "Preview draft"
      assert page.evaluate_script("document.documentElement.scrollWidth <= innerWidth")
    end
  end

  test "the editor shows the saved publication status at every screen size" do
    log_in_as users(:alex)
    article = HowTo.new
    article.save_content!(title: "Camping", permissions: [ "Trip admin" ], version: 0, steps: [ { text: "Tent poles" } ])
    check_editor_status(article, "Draft")
    article.publish!(version: article.lock_version)
    check_editor_status(article, "Published")
    article.save_content!(title: "Camping", permissions: [ "Trip admin" ], version: article.lock_version,
      steps: [ { text: "Sleeping bags" } ])
    check_editor_status(article, "Published")
  end

  test "editor Publish leaves edits in place and Set to draft saves them" do
    log_in_as users(:alex)
    article = HowTo.new
    article.save_content!(title: "Original", permissions: [ "Trip admin" ], version: 0, steps: [ { text: "First" } ])
    visit edit_admin_how_to_path(article)
    assert_selector "#how-to-status h2", text: "Edit — Original"
    fill_in "Article title", with: ""
    assert_selector "#how-to-status h2", exact_text: "Edit article"
    fill_in "Article title", with: "Unsaved"
    assert_selector "#how-to-status h2", text: "Edit — Unsaved"
    attach_file "Screenshot", Rails.root.join("test/fixtures/files/how_tos/no.png")
    click_button "Publish"
    assert_button "Set to draft", count: 2
    assert_current_path edit_admin_how_to_path(article)
    assert_selector "#how-to-status h2", text: "Edit — Unsaved"
    assert_type "#how-to-status .status", "14.4px", "600"
    [ 320, 390, 760, 1440 ].each do |width|
      set_width(width)
      assert page.evaluate_script("document.documentElement.scrollWidth <= innerWidth"), "Overflow at #{width}"
      all(".admin-form .form-actions", count: 2).each do |row|
        controls = row.all("button, input[type=submit], a")
        assert_equal [ "Save article", "Set to draft", "Cancel" ], controls.map { |el| el.text.presence || el.value }
        assert controls.all? { |el| el.evaluate_script("this.scrollWidth <= this.clientWidth && this.offsetHeight >= 44") }
        assert_equal 1, controls.map { |el| el.native.rect.y }.uniq.size, "Wrapped actions at #{width}"
      end
    end
    assert_equal "Original", article.reload.content["title"]
    assert_empty article.images
    assert_field "Article title", with: "Unsaved"
    assert_selector ".how-to-step img"
    first(:button, "Set to draft").click
    assert_button "Publish"
    assert_not article.reload.published?
    assert_equal "Unsaved", article.content["title"]
    assert_equal 1, article.images.count
    assert_field "Article title", with: "Unsaved"
    all(:button, "Save article", count: 2).first.click
    assert_current_path preview_admin_how_to_path(article)
    assert_equal "Unsaved", article.reload.content["title"]
    assert_equal 1, article.images.count
    assert_not article.published?
    click_link "Edit", exact: true
    assert_field "Article title"
    click_button "Publish"
    assert_button "Set to draft", count: 2
    fill_in "Article title", with: "Immediately visible"
    all(:button, "Save article", count: 2).first.click
    assert_current_path admin_how_to_path(article)
    assert_selector "h2", text: "Immediately visible"
    assert_selector ".how-to-step img"
  end

  test "set to draft retains invalid edits and saves reordered steps and files after correction" do
    log_in_as users(:alex)
    article = HowTo.new
    article.save_content!(title: "Original", permissions: [ "Trip admin" ], version: 0,
      steps: [ { text: "First" }, { text: "Remove me" } ])
    article.publish!(version: article.lock_version)
    before = article.attributes.deep_dup
    visit edit_admin_how_to_path(article)
    set_width(360)
    assert_text "Set to draft saves your edits and takes the article offline in one step."
    uncheck "Trip admin"
    fill_in "Article title", with: "Edited"
    all(:button, "Remove step").last.click
    within("#how-to-remove-step[open]") { click_button "Remove step" }
    assert_selector ".how-to-step", count: 1
    click_button "Add step"
    within(".how-to-step:last-child") do
      attach_file "Screenshot", Rails.root.join("test/fixtures/files/how_tos/yes.png")
      assert_selector ".how-to-screenshot[aria-label='Enlarge screenshot for Step 2']"
      click_button "Move step up"
    end
    first(:button, "Set to draft").click
    assert_selector "#how-to-status-error", text: "Add a title and instructions"
    assert_equal before, article.reload.attributes
    assert_empty article.images
    assert_field "Article title", with: "Edited"
    assert_unchecked_field "Trip admin"
    assert_selector ".how-to-screenshot img"
    all("textarea[name$='[text]']").first.set("New first")
    first(:button, "Set to draft").click
    assert_button "Publish"
    assert_not article.reload.published?
    assert_empty article.content["permissions"]
    assert_equal [ "New first", "First" ], article.content["steps"].pluck("text")
    assert_not article.content["steps"].first.key?("alt")
    assert_equal article.images.sole.id, article.content["steps"].first["image_id"]
    assert_equal before["lock_version"] + 1, article.lock_version
  end

  test "publishing checks saved roles and leaves unsaved selections intact" do
    log_in_as users(:alex)
    article = HowTo.new
    article.save_content!(title: "Original", permissions: [], version: 0, steps: [ { text: "First" } ])
    visit edit_admin_how_to_path(article)
    check "Finance admin"
    click_button "Publish"
    assert_selector "#how-to-status-error", text: "Save at least one role"
    assert_checked_field "Finance admin"
    assert_not article.reload.published?
    assert_empty article.content["permissions"]
    all(:button, "Save article", count: 2).first.click
    assert_current_path preview_admin_how_to_path(article)
    assert_checked_field "Finance admin", disabled: true
    click_button "Publish"
    assert_current_path admin_how_to_path(article)
    click_link "Edit", exact: true
    first(:button, "Set to draft").click
    assert_button "Publish"
    assert_not article.reload.published?
    assert_equal [ "Finance admin" ], article.content["permissions"]
  end

  test "editor fields fit saved text, pasted text and new steps as the screen resizes" do
    log_in_as users(:alex)
    article = HowTo.new
    article.save_content!(title: "A long article title " * 12, permissions: [ "Trip admin" ], version: 0,
      steps: [ { text: "Choose a participant and review the payment.\n" * 10 } ])
    visit edit_admin_how_to_path(article)
    assert_selector "main textarea", count: 2
    [ 1440, 760, 360, 1440 ].each do |width|
      set_width(width)
      assert_fields_fit
    end
    click_button "Add step"
    assert_selector "main textarea", count: 3
    box = all(".how-to-step").last.find_field("Instructions")
    initial = box.native.rect.height
    box.send_keys("Check the fee")
    page.driver.browser.execute_cdp("Input.insertText", text: "\nMore details" * 15)
    assert_operator box.native.rect.height, :>, initial
    box.send_keys(:enter, "Next line")
    assert_no_field "Screenshot description"
    set_width(360)
    assert_fields_fit
    box.set("Short")
    assert_operator box.native.rect.height, :<=, initial
    assert_fields_fit
    all(:button, "Save article", count: 2).first.click
    assert_current_path preview_admin_how_to_path(article)
    assert_equal "Short", article.reload.content["steps"].last["text"]
    assert_not article.content["steps"].last.key?("alt")
  end

  test "full-size screenshots open in place in the editor, preview and published article" do
    log_in_as users(:alex)
    visit new_admin_how_to_path
    set_width(360)
    fill_in "Article title", with: "Unsaved title"
    check "Site Admin"
    fill_in "Instructions", with: "Review the site"
    attach_file "Screenshot", Rails.root.join("test/fixtures/files/how_tos/site.png")
    check_screenshot_modal
    assert_field "Article title", with: "Unsaved title"
    all(:button, "Save article", count: 2).first.click
    assert_button "Publish"
    check_screenshot_modal
    click_button "Publish"
    assert_selector ".how-to-article .status", text: "PUBLISHED"
    assert_no_button "Set to draft"
    set_width(1440)
    check_screenshot_modal
    click_link "Edit", exact: true
    assert_field "Article title"
    fill_in "Article title", with: "Still editing"
    check_screenshot_modal
    assert_field "Article title", with: "Still editing"
    click_button "Remove screenshot"
    assert_no_selector ".how-to-screenshot"
  end

  test "How-To editors keep the Markdown reference and Page Copy offers responsive formatting controls" do
    log_in_as users(:alex)
    visit edit_admin_content_page_path("what_to_expect")
    assert_no_selector ".markdown-formatting-guide"
    toolbar = find("[aria-label='Text formatting']")
    assert_equal [ "Heading", "Bold", "Italic", "List item", "Link" ], toolbar.all("button", count: 5).map(&:text)
    [ 360, 760, 1440 ].each do |width|
      set_width(width)
      assert toolbar.evaluate_script("this.scrollWidth <= this.clientWidth && this.getBoundingClientRect().right <= innerWidth")
      assert page.evaluate_script("document.documentElement.scrollWidth <= innerWidth")
    end

    article = HowTo.new
    article.save_content!(title: "Instructions", permissions: [], version: 0, steps: [ { text: "First" } ])
    [ edit_admin_how_to_path(article), new_admin_how_to_path ].each do |path|
      visit path
      assert_selector "aside.markdown-formatting-guide h3", text: "Markdown quick reference", count: 1
      assert_link "Full Markdown Reference", href: "https://www.markdownguide.org/extended-syntax/"
      assert_selector ".markdown-formatting-guide li code", count: 5
      introduction = "You can use Markdown for rich formatting in text fields."
      assert_no_text "Use Markdown for headings"
      assert_selector ".how-to-note > fieldset.how-to-roles"
      assert_selector ".how-to-note + .how-to-note + .markdown-formatting-guide p", text: introduction
      assert_selector ".markdown-formatting-guide ~ div .how-to-step:first-child h3", text: "Step 1"
      [ 360, 760, 1440 ].each do |width|
        set_width(width)
        all(".how-to-note", count: 2).each do |note|
          assert note.evaluate_script("getComputedStyle(this).borderTopWidth === '1px' && this.scrollWidth <= this.clientWidth")
        end
        assert find(".markdown-formatting-guide").evaluate_script("this.scrollWidth <= this.clientWidth && this.getBoundingClientRect().right <= innerWidth")
        assert page.evaluate_script("document.documentElement.scrollWidth <= innerWidth")
      end
    end
  end

  test "reader preview and editor share type and action styles" do
    log_in_as users(:alex)
    article = HowTo.new
    article.save_content!(title: "Check access", permissions: [ "Trip admin" ], version: 0,
      steps: [ { text: "Select **Admin → Trips** and **Add Participant**.", upload: StringIO.new(Rails.root.join("test/fixtures/files/how_tos/no.png").binread) }, { text: "Second" }, { text: "Third" } ])
    article.publish!(version: article.lock_version)
    [ edit_admin_how_to_path(article), preview_admin_how_to_path(article), admin_how_to_path(article) ].each do |path|
      visit path
      [ 360, 760, 1440 ].each do |width|
        set_width(width)
        assert_type ".panel-header > h2", "24px", "600"
        assert_selector ".how-to-step > h3", count: 3
        assert_type ".how-to-step > h3", "20px", "600"
        assert_type ".how-to-article > h3, .how-to-roles legend, .how-to-note > strong, .markdown-formatting-heading h3", "20px", "600"
        assert_type "p, .checkbox-field, textarea, .markdown-formatting-guide li, .markdown-formatting-guide code, .markdown-formatting-heading a", "16px", "400"
        help = "You’ll need at least one of these permissions to do the work on the page."
        if path == edit_admin_how_to_path(article)
          assert_no_text help
          assert_selector "label[for='how_to_title'] .required-marker", text: "*"
          assert_type "label[for='how_to_title']", "20px", "600"
          assert_screenshot_gap(1)
          assert_button "Move step up", count: 3, disabled: :all
          assert_button "Move step down", count: 3, disabled: :all
          file_styles = page.evaluate_script(<<~JS)
            Array.from(document.querySelectorAll(".how-to-step input[type=file]")).map(input => {
              const file = getComputedStyle(input, "::file-selector-button")
              const secondary = getComputedStyle(document.querySelector(".admin-form .how-to-add-step"))
              const keys = ["fontSize", "fontWeight", "padding", "borderRadius", "borderColor", "color", "minHeight"]
              return [input.required, input.offsetHeight, keys.filter(key => file[key] !== secondary[key]).map(key => [key, file[key], secondary[key]])]
            })
          JS
          assert_equal [ [ false, 44, [] ] ] * 3, file_styles
          first("textarea[name$='[text]']").send_keys(:tab)
          assert_selector "input[type=file]:focus-visible"
        else
          back = find_link("Back to all articles", href: admin_how_tos_path).native.rect
          row = find(".how-to-article > .actions").native.rect
          edit = find_link("Edit", exact: true).native.rect
          download = find_link("Download PDF").native.rect
          assert_in_delta row.x, edit.x, 1
          assert_in_delta row.x + row.width, back.x + back.width, 1
          if width == 1440
            assert_in_delta edit.y, back.y, 1
            assert_operator back.x, :>, download.x + download.width + 10
          else
            assert back.y >= download.y + download.height || back.x >= download.x + download.width
          end
          assert_selector "#how-to-permissions + p #how-to-permissions-help", text: help
          assert_selector ".how-to-role-options[aria-describedby='how-to-permissions-help']"
          assert_type "#how-to-permissions-help", "14px", "400"
          assert_type ".how-to-copy strong", "16px", "700"
        end
        actions = page.evaluate_script(<<~JS)
          Array.from(document.querySelectorAll("main.how-tos .button")).filter(el => el.offsetHeight && !(innerWidth <= 480 && el.closest(".form-actions"))).map(el => {
            const style = getComputedStyle(el)
            return [style.fontSize, style.fontWeight, el.offsetHeight, style.padding, el.scrollWidth <= el.clientWidth]
          })
        JS
        assert_equal [ [ "16px", "600", 44, "8px 12px", true ] ], actions.uniq, "#{path} at #{width}px"
        assert page.evaluate_script("document.documentElement.scrollWidth <= innerWidth")
      end
    end
  end

  def assert_screenshot_gap(count)
    all(:button, "Remove screenshot", count: count).each do |button|
      button.execute_script('this.scrollIntoView({block: "center", behavior: "instant"})')
      above, below, height, scale, touch = button.evaluate_script(<<~JS)
        (function(button) {
          const box = button.getBoundingClientRect()
          const image = button.closest(".how-to-step").querySelector(".how-to-screenshot img").getBoundingClientRect()
          const actions = button.nextElementSibling.getBoundingClientRect()
          const hit = [-4, box.height + 4].every(y =>
            document.elementFromPoint(box.left + 12, box.top + y) === button)
          return [box.top - image.bottom, actions.top - box.bottom, box.height, box.width / button.offsetWidth, hit]
        })(this)
      JS
      assert_in_delta 6, above, 1
      assert_in_delta 21, below, 1
      assert_in_delta 35.2, height, 0.1
      assert_in_delta 0.8, scale, 0.01
      assert touch
    end
  end

  def assert_type(selector, size, weight)
    styles = page.evaluate_script(<<~JS, selector)
      Array.from(document.querySelector("main.how-tos").querySelectorAll(arguments[0]), el => {
        const style = getComputedStyle(el)
        return [style.fontSize, style.fontWeight]
      })
    JS
    assert_equal [ [ size, weight ] ], styles.uniq, selector
  end

  def check_screenshot_modal
    trigger = find(%q(button[aria-label="Enlarge screenshot for Step 1"]))
    assert_no_text "Open full-size screenshot in a new tab"
    assert page.evaluate_script("document.documentElement.scrollWidth <= innerWidth")
    trigger.execute_script('this.scrollIntoView({block: "center"}); this.focus()')
    original = page.evaluate_script("scrollY")
    [ :escape, :click, :backdrop ].each do |method|
      method == :escape ? trigger.send_keys(:enter) : trigger.click
      within("dialog[open][aria-label='Enlarged screenshot for Step 1']") do
        assert_selector "img" do |img|
          img.evaluate_script("this.naturalWidth === 1400 && this.clientWidth <= innerWidth && this.clientWidth > arguments[0].clientWidth", trigger)
        end
        close = find(%q(button[aria-label="Close screenshot"]))
        assert close.evaluate_script("document.activeElement === this")
        case method
        when :escape then close.send_keys(:escape)
        when :click then close.click
        when :backdrop
          find("div", match: :first).click(x: 12, y: 12)
          assert_selector "button.how-to-close"
          find("img").click
          assert_selector "button.how-to-close"
          browser = page.driver.browser
          if page.evaluate_script("innerWidth < 760")
            browser.execute_cdp("Input.dispatchTouchEvent", type: "touchStart", touchPoints: [ { x: 1, y: 1 } ])
            browser.execute_cdp("Input.dispatchTouchEvent", type: "touchEnd", touchPoints: [])
          else
            browser.action.move_to_location(1, 1).click.perform
          end
        end
      end
      assert_no_selector "dialog[open]"
      assert trigger.evaluate_script("document.activeElement === this")
      assert_in_delta original, page.evaluate_script("scrollY"), 1
    end
  end

  def assert_fields_fit
    assert page.evaluate_script("document.documentElement.scrollWidth <= innerWidth")
    all("main textarea").each do |field|
      assert field.evaluate_script("this.scrollHeight <= this.clientHeight && this.scrollWidth <= this.clientWidth"),
        "Overflow in #{field[:id]} at #{page.evaluate_script('innerWidth')}px"
    end
  end

  def check_read_only_roles
    assert_selector "h3#how-to-permissions", text: "Permissions needed"
    assert_no_text "Any checked role can do this task"
    [ 360, 760, 1440 ].each do |width|
      set_width(width)
      within "[role=group][aria-labelledby=how-to-permissions]" do
        assert_selector "input[type=checkbox][disabled]", count: HowTo::ROLES.size
        assert_unchecked_field "Site Admin", disabled: true
        assert_unchecked_field "Finance admin", disabled: true
        assert_checked_field "Trip admin", disabled: true
        assert_checked_field "Campsite coordinator", disabled: true
      end
      assert page.evaluate_script("document.documentElement.scrollWidth <= innerWidth")
    end
  end

  def check_editor_status(article, status)
    visit edit_admin_how_to_path(article)
    [ 360, 760, 1440 ].each do |width|
      set_width(width)
      lines = page.evaluate_script(<<~JS)
        Array.from(document.querySelectorAll(".how-to-roles > :is(legend, p)"), element => {
          const range = document.createRange()
          range.selectNodeContents(element.firstChild)
          return [range.getBoundingClientRect().left, getComputedStyle(element).fontWeight]
        })
      JS
      assert_equal 3, lines.size
      assert_equal 1, lines.map(&:first).uniq.size, "Misaligned permissions text at #{width}px"
      styles = page.evaluate_script(<<~JS)
        Array.from(document.querySelectorAll(".how-to-roles legend, .how-to-note > strong, .markdown-formatting-heading h3"), heading => {
          const style = getComputedStyle(heading)
          return [style.fontSize, style.fontWeight]
        })
      JS
      assert_equal [ [ "20px", "600" ] ] * 3, styles
      assert_equal "400", lines.second.last
      assert_selector ".how-to-roles legend .required-marker", visible: status == "Published" ? :visible : :hidden
      heading = find("#how-to-status h2").native.rect
      explanation = find("#how-to-status p").native.rect
      assert_in_delta 8, explanation.y - heading.y - heading.height, 1
      badge = find("main .panel-header .status")
      assert_equal status, badge.evaluate_script("this.textContent.trim()")
      assert badge.evaluate_script("this.getBoundingClientRect().right <= innerWidth && this.scrollWidth <= this.clientWidth")
      assert page.evaluate_script("document.documentElement.scrollWidth <= innerWidth")
    end
  end

  def set_width(width)
    page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride",
      width: width, height: 900, deviceScaleFactor: 1, mobile: width <= 760)
    assert_equal width, page.evaluate_script("innerWidth")
  end

  def check_widths
    [ 360, 760, 1024, 1440 ].each do |width|
      set_width(width)
      assert_selector "h1", visible: :all, count: 1
      assert page.evaluate_script("document.documentElement.scrollWidth <= innerWidth"), "#{current_path} overflow at #{width}"
      assert_selector ".admin-nav-shell > .admin-public-link" if width <= 980
      find(".admin-brand .site-name").execute_script("this.focus()")
      if width <= 980
        page.driver.browser.action.send_keys(:tab).perform
        assert_selector ".admin-public-link:focus"
      end
      page.driver.browser.action.send_keys(:tab).perform
      assert_selector ".admin-nav-shell :focus", visible: :all
    end
  end
end

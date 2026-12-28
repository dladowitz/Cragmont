require "application_system_test_case"

class WaiverManagementTest < ApplicationSystemTestCase
  setup do
    @admin = assign_role(users(:alex), :platform_admin)
    @signer = users(:sam)
    @site = campsites(:yosemite_a)
    signup = create_campsite_signup!(campsite: @site, user: @signer)
    2.times { attach_test_waiver_to(signup) }
    log_in_as @admin
  end

  teardown do
    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
  end

  test "the red instruction above the release clears when the participant reaches the end" do
    visit trip_path(@site.trip)
    within("#campsite-#{@site.id}") { click_button "Sign up for this campsite" }
    within "dialog[open]" do
      find("input[name='campsite_signup[checkout_date]']").execute_script(
        "this.value = arguments[0]; this.dispatchEvent(new Event('input', { bubbles: true }))", (@site.arrival_date + 1.day).iso8601)
      click_button "Next"
      assert_selector ".check-in-check-out-copy p", count: 5
      check_widths("check-in") { assert find(".check-in-check-out-copy").evaluate_script("this.scrollWidth <= this.clientWidth") }
      find_button("I agree to communicate with others in my site").send_keys(:enter)
      click_button "Agree and Sign Waiver"
      assert_selector ".waiver-text:focus"
      check_widths("scroll-notice")
      check_signature_unlock
    end
    visit new_profile_waiver_path
    check_signature_unlock
  end

  test "the participant link shows the chosen nights instead of repeating the date prompt during signing" do
    signup = create_campsite_signup!(campsite: @site, user: @admin, arrival_date: nil, checkout_date: nil)
    signup.payments.create!(source: "waived", status: "waived", amount_cents: 0, waived_reason: "Comp",
      pricing_snapshot: CampsiteSignupPricing.zero.snapshot)
    minor = WaiverVersion.start_draft!(waiver_versions(:original), major_release: false)
    minor.update!(acknowledgement: "Review first", release: "Review release", description: "Test")
    minor.publish!(@admin, expected_lock: minor.lock_version)
    visit trip_path(@site.trip, complete_signup: signup.signed_id(purpose: :complete_participant_details))
    within "dialog[open]" do
      assert_text "Please select dates you will be attending"
      assert_text "Available June 12, 2026 to June 15, 2026"
      find("input[name='campsite_signup[checkout_date]']").execute_script(
        "this.value = arguments[0]; this.dispatchEvent(new Event('input', { bubbles: true }))", (@site.arrival_date + 1.day).iso8601)
      click_button "Next"
      click_button "I agree to communicate with others in my site"
      assert_text "Review first"
      assert_no_selector ".waiver-intro-copy", text: /v1\.001|every calendar year|sign again/
      assert_selector ".waiver-signing-note", text: "Cragmont requires a signed waiver every calendar year."
      assert_selector ".waiver-signing-note", text: "A major change to the waiver may require you to sign again that year."
      assert_no_text "In rare cases"
      assert_selector ".waiver-signing-note strong", text: "2026 · v1.001"
      check_widths("acknowledgement")
      label = find(".waiver-intro-footer span").native.rect
      cancel = find(".waiver-intro-footer button", text: "Cancel").native.rect
      assert_operator label.x + label.width, :<, cancel.x
      assert_in_delta label.y + label.height / 2, cancel.y + cancel.height / 2, 2
      assert_no_text "Please select dates"
      assert_no_text "Available June"
      assert_text "Attending June 12, 2026 to June 13, 2026"
      click_button "Agree and Sign Waiver"
      assert_text "Review release"
      assert_selector ".waiver-scroll-notice.is-ready", text: "You can now sign below."
      assert_no_selector ".waiver-document", text: /every calendar year|sign again/
      assert_selector ".waiver-signature-actions .waiver-signing-note", text: /every calendar year.*sign again that year/m
      assert_selector ".waiver-signature-actions .waiver-signing-note strong", text: "2026 · v1.001"
      check_widths("signature-footer")
      assert_no_text "Please select dates"
      assert_text "Attending June 12, 2026 to June 13, 2026"
      find("canvas.signature-pad").click
      click_button "Complete"
    end
    assert_text "Your trip details have been submitted."
    assert_equal @site.arrival_date + 1.day, signup.reload.checkout_date
    assert signup.waiver_signed?
  end

  test "superseded status stays on one line and supporting documents can be added after publication" do
    original = waiver_versions(:original)
    minor = WaiverVersion.start_draft!(original, major_release: false)
    minor.update!(description: "New wording")
    minor.publish!(@admin, expected_lock: minor.lock_version)
    visit admin_waiver_versions_path
    assert_selector "td[data-label='Status'] .status", text: /superseded/i
    check_widths("history") do
      badge = find("td[data-label='Status'] .archived-status")
      assert badge.evaluate_script("this.clientHeight < 2 * parseFloat(getComputedStyle(this).lineHeight) && this.scrollWidth <= this.clientWidth")
    end
    click_link original.number, exact: true
    Tempfile.create([ "legal-review-notes-for-this-version", ".pdf" ], binmode: true) do |file|
      file.write(Prawn::Document.new { |pdf| pdf.text "Review" }.render)
      file.flush
      attach_file "Add files", file.path
      click_button "Upload documents"
      assert_link File.basename(file.path)
      assert_no_field "Remove"
      check_widths("supporting-documents")
    end
  end

  test "profile opens only the latest signed waiver even when an earlier signature covers a later trip year" do
    copies = [ Date.current.year + 1, Date.current.year ].map do |year|
      WaiverCreator.new(user: @admin, signature: WaiverSignatureData.new(SIGNATURE_DATA_URL),
        acknowledged_at: Time.current, request: ActionDispatch::TestRequest.create,
        waiver_year: year, reference: WaiverSigning.new(user: @admin, year: year).reference).create!
    end
    visit profile_path
    assert_no_link "Sign waiver"
    assert_selector ".details-list dt", exact_text: "Latest signed waiver", count: 1
    check_widths("profile-latest") do
      assert_equal "400", find("button[aria-controls='profile-latest-waiver']").native.css_value("font-weight")
    end
    button = find("button[aria-controls='profile-latest-waiver']")
    assert_equal PacificTime.date(copies.last.waiver_signed_at).strftime("%b %-d, %Y"), button.text
    button.send_keys(:enter)
    within "dialog[open]" do
      assert_selector "h2", text: "Signed waiver"
      assert_link "Download Waiver", href: rails_blob_path(copies.last.document, disposition: "attachment")
      click_button "Close"
    end
    assert_no_selector "dialog[open]"
    assert button.matches_css?(":focus")
  end

  test "waiver backup prevents duplicate requests and allows retry after failure" do
    visit admin_waivers_path
    page.execute_script(<<~JS)
      const fetchBackup = window.fetch.bind(window)
      window.backupRequests = 0
      window.fetch = (url, options) => {
        if (url !== document.querySelector(".waiver-backup").action) return fetchBackup(url, options)
        window.backupRequests++
        if (window.backupRequests > 1) {
          return fetchBackup(url, options).then(response => {
            const read = response.blob.bind(response)
            response.blob = () => new Promise(resolve => { window.finishBackup = () => resolve(read()) })
            return response
          })
        }
        return new Promise(resolve => { window.failBackup = () => resolve(new Response("", {status: 503})) })
      }
    JS
    find_button("Backup waivers").send_keys(:enter)
    assert_button "Preparing ZIP…", disabled: true
    assert_text "Your download will start automatically."
    check_widths("backup")
    page.execute_script("document.querySelector('.waiver-backup').requestSubmit()")
    assert_equal 1, page.evaluate_script("window.backupRequests")
    page.execute_script("window.failBackup()")
    assert_text "Couldn’t download the ZIP. Please try again."
    browser = page.driver.browser
    Dir.mktmpdir do |dir|
      browser.execute_cdp("Browser.setDownloadBehavior", behavior: "allow", downloadPath: dir)
      click_button "Backup waivers"
      assert_text "ZIP download started."
      assert_button "Downloading ZIP…", disabled: true
      assert_no_text "ZIP download finished."
      page.execute_script("window.finishBackup()")
      assert_text "ZIP download finished."
      assert_no_text "ZIP download started."
      assert_button "Backup waivers", disabled: false
      file = File.join(dir, "cragmont-waivers-#{Date.current}.zip")
      Selenium::WebDriver::Wait.new(timeout: 5).until { File.exist?(file) }
      Zip::File.open(file) { |zip| assert_equal 2, zip.glob("signed/**/*.pdf").size }
    ensure
      browser.execute_cdp("Browser.setDownloadBehavior", behavior: "default")
    end
  end

  test "waiver PDFs open in place and download the selected original" do
    visit admin_waivers_path
    fill_in "Search signers", with: @signer.email
    find("#waiver-results summary").send_keys(:enter)
    earlier = @signer.waivers.current_first.last
    link = find_link(href: admin_waiver_path(earlier))
    link.send_keys(:enter)
    assert_selector "dialog[open] iframe[src^='blob:'][src*='toolbar=0']"
    assert_selector "dialog[open] button:focus", text: "Close"
    assert_selector "#waiver-pdf-title", text: @signer.full_name
    assert_current_path admin_waivers_path
    assert_equal 1, page.windows.size
    check_widths("pdf") do
      assert find("dialog[open]").evaluate_script("this.scrollWidth <= this.clientWidth")
      assert_link "Download"
    end
    browser = page.driver.browser
    Dir.mktmpdir do |dir|
      browser.execute_cdp("Browser.setDownloadBehavior", behavior: "allow", downloadPath: dir)
      click_link "Download"
      file = File.join(dir, earlier.document.filename.to_s)
      Selenium::WebDriver::Wait.new(timeout: 5).until { File.exist?(file) }
      assert_equal earlier.document.download, File.binread(file)
    ensure
      browser.execute_cdp("Browser.setDownloadBehavior", behavior: "default")
    end
    page.send_keys(:escape)
    assert_no_selector "dialog[open]"
    assert link.matches_css?(":focus")
    assert_field "Search signers", with: @signer.email
    assert_selector "#waiver-results details[open]"
    assert_no_selector "#waiver-pdf iframe[src]", visible: :all

    click_link @signer.full_name
    within(".admin-user-waivers-table") { first("a", text: "View").click }
    assert_selector "dialog[open] a[download='#{@signer.waivers.current_first.first.document.filename}']"
    click_button "Close"
    assert_current_path admin_user_path(@signer)

    original = waiver_versions(:original)
    visit admin_waiver_version_path(original)
    click_link "Preview PDF"
    assert_selector "dialog[open] a[download='Cragmont-#{original.number}-preview.pdf']"
    assert_text "Unsigned preview"
    click_button "Close"
    assert_current_path admin_waiver_version_path(original)
  end

  test "unavailable PDFs keep the directory open without offering the previous download" do
    latest, earlier = @signer.waivers.current_first
    earlier.document.blob.delete
    visit admin_waivers_path
    find_link(href: admin_waiver_path(latest)).click
    assert_link "Download"
    click_button "Close"
    find("#waiver-results summary").click
    find_link(href: admin_waiver_path(earlier)).click
    assert_selector "dialog[open] [role=status]", text: "Couldn’t load this PDF"
    assert_no_selector "dialog[open] a[download]"
    assert_no_selector "dialog[open] iframe[src]", visible: :all
    click_button "Close"
    assert_current_path admin_waivers_path
  end

  test "search, review, and edit on phone, tablet and desktop" do
    visit admin_waivers_path
    fill_in "Search signers", with: "unmatched"
    assert_text "No users found"
    fill_in "Search signers", with: @signer.email.upcase
    assert_link @signer.full_name, href: admin_user_path(@signer)
    assert_selector "#waiver-results .waiver-signed-date", count: 1
    find("#waiver-results summary").send_keys(:enter)
    assert_selector "#waiver-results a[aria-controls='waiver-pdf']", count: 2
    check_widths("directory") do
      latest, earlier = all(".signed-copies a", count: 2).map { |link| link.native.rect }
      assert_operator earlier.x, :>, latest.x
      all(".waiver-signed-date", count: 2).zip([ latest, earlier ]).each do |date, link|
        assert_in_delta link.x, date.native.rect.x, 1
        assert_operator date.native.rect.y, :>, link.y
      end
    end
    find("#waiver-results summary").click
    assert_selector "#waiver-results .waiver-signed-date", count: 1
    click_link "Version history"
    assert_text "Current version"
    check_widths("versions")
    find("button", text: "Reset all waiver statuses").send_keys(:enter)
    assert_selector "dialog[open] button:focus", text: "Cancel"
    page.send_keys(:escape)
    assert_no_selector "dialog[open]"
    assert_empty WaiverReset.all
    click_link "Edit draft"
    assert_field "Reason for update"
    check_widths("editor")
    all(".waiver-editor .content-page-editor", count: 2).each do |section|
      editor = section.find(".content-page-editor-field").native.rect
      preview = section.find(".content-page-preview-panel").native.rect
      assert_in_delta editor.width, preview.width, 1
      assert_in_delta editor.y, preview.y, 1
      assert_operator preview.x, :>, editor.x
    end
    reason = find_field("Reason for update")
    visible_rows = reason.evaluate_script(<<~JS)
      (() => {
        const style = getComputedStyle(this)
        return (this.clientHeight - parseFloat(style.paddingTop) - parseFloat(style.paddingBottom)) / parseFloat(style.lineHeight)
      })()
    JS
    assert_in_delta 3, visible_rows, 0.05
    description = reason.native.rect
    authors = find_field("Primary authors").native.rect
    reviewers = find_field("People who helped write or review").native.rect
    assert_in_delta description.width, reviewers.width, 1
    assert_in_delta description.y, authors.y, 1
    assert_in_delta authors.x, reviewers.x, 1
    assert_operator reviewers.y, :>, authors.y + authors.height
    assert_operator reviewers.x, :>, description.x
    fill_in "Reason for update", with: "Test review"
    within first(".content-page-editor") do
      click_button "Bold"
      find("textarea").send_keys("Review this")
      assert_selector ".content-page-preview strong", text: "Review this"
    end
    fill_in "Full legal release", with: "## Test release\n\n- Item 1\n- Item 2"
    assert_selector ".content-page-preview li", count: 2
    click_button "Save draft"
    assert_link "Preview PDF"
    find(".flash-dismiss").click if has_selector?(".flash-dismiss", wait: 0)
    assert_no_selector ".flash"
    check_widths("review")
    overview = find(".waiver-draft-overview").native.rect
    details = find(".waiver-version-details").native.rect
    panel = find(".waiver-publish").native.rect
    publish = find(".waiver-publish button").native.rect
    description = find(".waiver-publish > p").native.rect
    assert_operator description.y + description.height, :<, publish.y
    assert_operator publish.width, :<=, description.width * 0.45 + 1
    actions = all(".waiver-draft-overview > .actions a", count: 3)
    assert_equal 1, actions.map { |link| link.native.rect.width }.uniq.count
    assert_operator actions.first.native.rect.width, :<, publish.width
    assert_equal [ "View all versions", "Preview PDF", "Edit draft" ], actions.map(&:text)
    assert_link "View all versions", href: admin_waiver_versions_path
    assert_operator details.x + details.width, :<, publish.x
    gap = panel.x - (details.x + details.width)
    actions.each do |link|
      button = link.native.rect
      assert_in_delta overview.x + overview.width, button.x + button.width, 1
      assert_in_delta gap, button.x - (panel.x + panel.width), 1
      assert_operator publish.height, :>, button.height
    end
    click_button "Publish waiver"
    within "dialog[open]" do
      click_button "Cancel"
    end
    assert_not waiver_versions(:upcoming).reload.published?
  end

  test "a major draft saves authors and reviewers independently alongside the legal details" do
    draft = waiver_versions(:upcoming)
    visit edit_admin_waiver_version_path(draft)
    fill_in "Reason for update", with: "Review the new release"
    fill_in "Lawyer name", with: "Elena Example"
    fill_in "Law firm name", with: "Example Law"
    fill_in "Email address", with: "elena@example.com"
    fill_in "Phone number", with: "555-0111"
    fill_in "Website URL", with: "https://example.com/team"
    click_button "Add lawyer"
    within all(".waiver-lawyer", count: 2).last do
      assert_selector "input:focus"
      fill_in "Lawyer name", with: "Kim Example"
      fill_in "Law firm name", with: "Second Firm"
    end
    fill_in "Approximate legal cost (USD)", with: "123.45"
    check_widths("lawyers")
    all(".waiver-lawyer", count: 2).each do |entry|
      inputs = entry.all("input", count: 5)
      assert_equal %w[text text email tel url], inputs.map { |input| input[:type] }
      inputs.map { |input| input.native.rect }.each_cons(2) do |above, below|
        assert_in_delta above.x, below.x, 1
        assert_operator below.y, :>, above.y + above.height
      end
    end
    fill_in "People who helped write or review", with: @signer.email
    within("#waiver-reviewer-results") { click_button "Add" }
    search = find_field("Primary authors")
    [ @signer.email, @admin.full_name ].each do |query|
      search.set(query)
      within("#waiver-author-results") { click_button "Add" }
    end
    assert_selector ".waiver-author-list li", count: 2
    assert_selector ".waiver-reviewer-list li", count: 1
    check_widths("authors")
    click_button "Save draft"
    assert_selector "#waiver-authors + ul li", count: 2
    assert_selector "#waiver-review-credits + ul li", text: @signer.full_name, count: 1
    assert_text "Example Law"
    assert_text "Kim Example · Second Firm"
    assert_link "elena@example.com", href: "mailto:elena@example.com"
    assert_link "https://example.com/team", href: "https://example.com/team"
    assert_text "555-0111"
    assert_text "$123.45"
    assert_no_text "First trip year"
    check_widths("credits")
    headings = all(".waiver-attribution h3", count: 4).map { |heading| heading.native.rect }
    headings.each_cons(2) do |left, right|
      assert_in_delta left.y, right.y, 1
      assert_operator right.x, :>, left.x
    end
    find_link("Edit draft").send_keys(:enter)
    assert_selector ".waiver-author-list li", count: 2
    within all(".waiver-lawyer", count: 2).last do
      assert_field "Law firm name", with: "Second Firm"
      click_button "Remove lawyer"
    end
    within(".waiver-author-list li", text: @signer.full_name) { click_button "Remove" }
    assert_selector ".waiver-reviewer-list li", text: @signer.full_name
    click_button "Save draft"
    assert_selector "#waiver-authors + ul li", text: @admin.full_name
    assert_equal [ @admin.id ], draft.reload.author_snapshots.pluck("id")
    assert_equal [ @signer.id ], draft.reviewer_snapshots.pluck("id")
    assert_equal "Elena Example", draft.lawyer_contacts.sole["name"]
  end

  test "a minor draft accepts a searchable list of people, including non-members" do
    visit admin_waiver_versions_path
    click_button "New minor version from v1.000"
    fill_in "Reason for update", with: "Review changes"
    search = find_field("People who helped write or review")
    search.set("unmatched")
    assert_text "No users found."
    search.set(@signer.email.upcase)
    assert_selector "#waiver-reviewer-results li", text: @signer.full_name
    search.send_keys(:enter)
    assert_selector ".waiver-reviewer-list li", text: @signer.full_name
    search.set(@signer.first_name)
    assert_text "Already added."
    search.set(@admin.last_name)
    assert_selector "#waiver-reviewer-results li", text: @admin.full_name
    check_widths("reviewers")
    within("#waiver-reviewer-results") { click_button "Add" }
    assert_selector ".waiver-reviewer-list li", count: 2
    click_button "Save draft"
    assert_selector ".waiver-publish button", text: "Publish waiver"
    assert_selector ".waiver-publish > h3 + p", text: "Once published, this waiver will be used for new signatures on all trips."
    assert_no_text "Internal review notes"
    assert_selector "#waiver-review-credits", text: "People who helped write or review"
    assert_equal [ @signer.full_name, @admin.full_name ], all("#waiver-review-credits + ul li", count: 2).map(&:text)
    find(".flash-dismiss").click if has_selector?(".flash-dismiss", wait: 0)
    click_link "Edit draft"
    assert_selector ".waiver-reviewer-list li", count: 2
    within(".waiver-reviewer-list") { 2.times { first("button").click } }
    click_button "Save draft"
    assert_selector ".waiver-publish button", text: "Publish waiver"
    assert_selector "#waiver-review-credits + p", text: "No one listed."
    assert_empty WaiverVersion.find_by!(major: 1, minor: 1).reviewer_snapshots
  end

  test "opening the trip waiver refreshes the version then keeps both sections together" do
    visit trip_path(@site.trip)
    within("#campsite-#{@site.id}") { click_button "Sign up for this campsite" }
    minor = WaiverVersion.start_draft!(waiver_versions(:original), major_release: false)
    minor.update!(acknowledgement: "New acknowledgment", release: "## First copy", description: "Updated")
    minor.publish!(@admin, expected_lock: minor.lock_version)
    within "dialog[open]" do
      find("input[name='campsite_signup[checkout_date]']").execute_script(
        "this.value = arguments[0]; this.dispatchEvent(new Event('input', { bubbles: true }))", (@site.arrival_date + 1.day).iso8601)
      click_button "Next"
      click_button "I agree to communicate with others in my site" if has_button?("I agree to communicate with others in my site", wait: 1)
      assert_text "New acknowledgment"
      assert_text "v1.001"
    end

    using_session(:publisher) do
      log_in_as @admin
      visit admin_waiver_versions_path
      click_button "New minor version from v1.001"
      fill_in "Reason for update", with: "Another revision"
      fill_in "Full legal release", with: "## Second copy"
      click_button "Save draft"
      click_button "Publish waiver"
      within("dialog[open]") { click_button "Publish v1.002" }
      assert_text "v1.002 published"
    end

    within "dialog[open]" do
      click_button "Agree and Sign Waiver"
      assert_text "First copy"
      assert_selector ".waiver-signature-actions .waiver-signing-note strong", text: "2026 · v1.001"
      assert_no_text "Second copy"
      find("canvas.signature-pad").click
      click_button "Sign Up"
    end
    assert_text "You are confirmed for this campsite."
    signed = @admin.waivers.sole
    assert_equal minor, signed.waiver_version
    assert_equal minor.release, signed.waiver_text
    assert signed.document.download.start_with?("%PDF")
    visit new_profile_waiver_path
    assert_text "Second copy"
  end

  test "text sizes apply to the current line in each editor and carry through to signing" do
    visit admin_waiver_versions_path
    click_button "New minor version from v1.000"
    fill_in "Reason for update", with: "Text sizes"
    all(".content-page-editor", count: 2).each do |editor|
      within editor do
        field = find("textarea")
        field.set("Normal line\n\nLarge line\n\nLargest line")
        field.execute_script("this.focus(); this.setSelectionRange(15, 15)")
        select "Large", from: "Text size"
        assert_selector ".content-page-preview h2", text: "Large line"
        assert_equal 18, field.evaluate_script("this.selectionStart")
        assert_equal 18, field.evaluate_script("this.selectionEnd")
        select "Normal", from: "Text size"
        assert_no_selector ".content-page-preview h2"
        select "Large", from: "Text size"
        field.execute_script("this.setSelectionRange(this.value.length, this.value.length)")
        select "Extra large", from: "Text size"
        assert_equal "Normal line\n\n## Large line\n\n# Largest line", field.value
      end
    end
    check_text_sizes
    click_button "Save draft"
    assert_selector ".waiver-draft-overview"
    check_text_sizes
    click_button "Publish waiver"
    within("dialog[open]") { click_button "Publish v1.001" }
    assert_text "v1.001 published"
    check_text_sizes
    visit new_profile_waiver_path
    check_text_sizes
  end

  test "format a whole line including terminal whitespace and keep it formatted after saving" do
    visit edit_admin_waiver_version_path(waiver_versions(:upcoming))
    fill_in "Reason for update", with: "Emphasis"
    fill_in "Plain-language acknowledgment", with: "I understand"
    fill_in "Full legal release", with: "Heading\n\nRead carefully. Next."
    within all(".content-page-editor").last do
      field = find("textarea")
      field.execute_script("this.setSelectionRange(0, 8)")
      click_button "Italic"
      assert_selector ".content-page-preview em", text: "Heading"
      field.execute_script("this.setSelectionRange(this.value.indexOf('Read'), this.value.indexOf('Next'))")
      click_button "Bold"
      assert_selector ".content-page-preview strong", text: "Read carefully."
      assert_equal "*Heading*\n\n**Read carefully.** Next.", field.value
    end
    click_button "Save draft"
    assert_selector ".waiver-document em", text: "Heading"
    assert_selector ".waiver-document strong", text: "Read carefully."
  end

  test "both preview columns line up with the source text and follow the active paragraph" do
    draft = waiver_versions(:upcoming)
    text = "First line\nSecond line\n\nNext paragraph\n\n**Last paragraph**"
    draft.update!(description: "Alignment", acknowledgement: text, release: text)
    visit edit_admin_waiver_version_path(draft)
    [ 1440, 960 ].each do |width|
      page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: width, height: 900, deviceScaleFactor: 1, mobile: false)
      all(".content-page-editor", count: 2).each do |editor|
        field = editor.find("textarea")
        preview = editor.find(".content-page-preview")
        assert_in_delta field.native.rect.width, preview.native.rect.width, 1
        assert_in_delta field.native.rect.y, preview.native.rect.y, 1
        top = field.evaluate_script("this.getBoundingClientRect().top + this.clientTop + parseFloat(getComputedStyle(this).paddingTop)")
        line = field.evaluate_script("parseFloat(getComputedStyle(this).lineHeight)")
        # Measure together so a live preview refresh cannot replace a paragraph between reads.
        positions = preview.evaluate_script("Array.from(this.querySelectorAll('p'), p => p.getBoundingClientRect().top)")
        assert_equal 3, positions.size
        [ 0, 3, 5 ].zip(positions).each do |offset, position|
          assert_in_delta top + offset * line, position, 1
        end
        field.execute_script("this.focus(); this.setSelectionRange(26, 26)")
        assert_selector ".preview-current-block", text: "Next paragraph", count: 1
        field.send_keys(:end)
        field.execute_script("this.setSelectionRange(this.value.length, this.value.length)")
        assert_selector ".preview-current-block", text: "Last paragraph", count: 1
      end
      save_screenshot(Rails.root.join("tmp/screenshots/waiver-alignment-#{width}.png"))
    end
  end

  test "long waiver fields grow and shrink with the text and reflow without internal scrolling" do
    draft = waiver_versions(:upcoming)
    paragraph = "A long paragraph of waiver text that wraps onto multiple lines in a narrow editor. " * 3
    draft.update!(description: "Long waiver", acknowledgement: paragraph * 4, release: paragraph * 12)
    visit edit_admin_waiver_version_path(draft)
    fields = all(".content-page-editor textarea", count: 2)
    [ 1440, 760, 360, 1440 ].each do |width|
      page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: width, height: 900, deviceScaleFactor: 1, mobile: false)
      fields.each do |field|
        assert field.evaluate_script("this.scrollHeight <= this.clientHeight + 1"), "Internal scrolling at #{width}px"
      end
      assert page.evaluate_script("document.documentElement.scrollWidth <= window.innerWidth")
    end
    fields.each do |field|
      original = field.native.rect.height
      field.execute_script("this.value += arguments[0]; this.dispatchEvent(new Event('input', { bubbles: true }))", "\nMore text" * 30)
      assert_operator field.native.rect.height, :>, original
      assert field.evaluate_script("this.scrollHeight <= this.clientHeight + 1")
      field.set("Short copy")
      assert_operator field.native.rect.height, :<, original
    end
  end

  test "single returns and blank lines keep their spacing through publication and signing" do
    visit admin_waiver_versions_path
    click_button "New minor version from v1.000"
    fill_in "Reason for update", with: "Spacing"
    text = "First line\nSecond line\n\nNext paragraph"
    fill_in "Plain-language acknowledgment", with: text
    fill_in "Full legal release", with: text
    check_paragraphs
    click_button "Save draft"
    assert_link "Preview PDF"
    check_paragraphs
    click_button "Publish waiver"
    within("dialog[open]") { click_button "Publish v1.001" }
    assert_text "v1.001 published"
    check_paragraphs
    visit new_profile_waiver_path
    check_paragraphs
  end

  test "Page Copy lines up the campsite message and follows edits to the active paragraph" do
    visit admin_content_path
    click_link "Edit Campsite Check-in & Check-out"
    assert_field "Agreement button text", with: "I agree to communicate with others in my site"
    field = find("#content_page_body")
    preview = find(".content-page-preview")
    assert_equal ContentPage::CAMPSITE_CHECK_IN_BODY, field.value
    assert_selector ".content-page-preview p", count: 5
    check_widths("campsite-copy") do
      assert field.evaluate_script("this.scrollHeight <= this.clientHeight + 1")
      if page.evaluate_script("window.innerWidth > 900")
        assert_in_delta field.native.rect.width, preview.native.rect.width, 1
        assert_in_delta field.native.rect.y, preview.native.rect.y, 1
        assert_in_delta field.native.rect.height, preview.native.rect.height, 2
      else
        assert_operator preview.native.rect.y, :>, field.native.rect.y
      end
    end
    field.execute_script("this.focus(); this.setSelectionRange(this.value.indexOf('Plans change'), this.value.indexOf('Plans change'))")
    assert_selector ".preview-current-block", text: "Plans change"
    field.send_keys("**Hello!** ")
    assert_selector ".preview-current-block strong", text: "Hello!"
  end

  test "the campsite toolbar formats text and inserts a link without saving early" do
    visit edit_admin_content_page_path("campsite_check_in")
    field = find("#content_page_body")
    field.set("Our campsite\n\nContact your group.\n\nArrivals\nDepartures\n\nTrip guide")
    { "Our campsite" => "Heading", "Contact" => "Bold", "group" => "Italic",
      "Arrivals\nDepartures" => "List item", "Trip guide" => "Link" }.each do |text, name|
      first = field.value.index(text)
      field.execute_script("this.focus(); this.setSelectionRange(arguments[0], arguments[1])", first, first + text.length)
      click_button name, exact: true
    end
    within "dialog[open]" do
      assert_field "Link text", with: "Trip guide"
      fill_in "Web address", with: "https://example.org/trip"
      click_button "Insert link"
    end
    within ".content-page-preview" do
      assert_selector "h2", text: "Our campsite"
      assert_selector "strong", text: "Contact"
      assert_selector "em", text: "group"
      assert_selector "li", count: 2
      assert_link "Trip guide", href: "https://example.org/trip"
    end
    assert_equal ContentPage::CAMPSITE_CHECK_IN_BODY, ContentPage.current!("campsite_check_in").body
    click_button "Save content"
    assert_text "Content page was updated."
    assert_includes ContentPage.current!("campsite_check_in").body, "[Trip guide](https://example.org/trip)"
  end

  private

  def check_signature_unlock
    notice = find(".waiver-scroll-notice", text: "Scroll to the bottom of the waiver to unlock the signature box.")
    release = find(".waiver-text")
    assert_operator notice.native.rect.y, :<, release.native.rect.y
    assert_equal "rgb(169, 46, 44)", notice.evaluate_script("getComputedStyle(this).color")
    assert_selector "canvas.disabled[aria-disabled=true]"
    assert_no_selector ".waiver-document", text: /unlock the signature box/
    release.execute_script("this.scrollTop = this.scrollHeight")
    assert_selector ".waiver-scroll-notice.is-ready", text: "You can now sign below."
    assert_selector "canvas[aria-disabled=false]:not(.disabled)"
    release.execute_script("this.scrollTop = 0")
    find("canvas.signature-pad").click
    assert_selector "button[type=submit]:enabled"
  end

  def check_text_sizes
    assert_selector ".waiver-markdown h1", text: "Largest line", count: 2
    all(".waiver-markdown", count: 2).each do |section|
      sizes = %w[p h2 h1].map { |tag| section.find(tag).evaluate_script("parseFloat(getComputedStyle(this).fontSize)") }
      assert_operator sizes[0], :<, sizes[1]
      assert_operator sizes[1], :<, sizes[2]
    end
  end

  def check_paragraphs
    assert_selector ".waiver-markdown > p + p", text: "Next paragraph", count: 2
    assert_selector ".waiver-markdown > p:first-child br", count: 2, visible: :all
    all(".waiver-markdown > p + p").each do |paragraph|
      gap = paragraph.evaluate_script("this.getBoundingClientRect().top - this.previousElementSibling.getBoundingClientRect().bottom")
      line_height = paragraph.evaluate_script("parseFloat(getComputedStyle(this).lineHeight)")
      assert_in_delta line_height, gap, 1
    end
  end

  def check_widths(name)
    [ 360, 760, 1440 ].each do |width|
      page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: width, height: 900, deviceScaleFactor: 1, mobile: false)
      assert page.evaluate_script("document.documentElement.scrollWidth <= window.innerWidth"), "#{name} overflows at #{width}"
      yield if block_given?
      save_screenshot(Rails.root.join("tmp/screenshots/waiver-#{name}-#{width}.png"))
    end
  end
end

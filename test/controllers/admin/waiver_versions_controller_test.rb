require "test_helper"

class Admin::WaiverVersionsControllerTest < ActionDispatch::IntegrationTest
  setup do
    @admin = users(:alex)
    @draft = waiver_versions(:upcoming)
    @fields = { description: "Updated wording", acknowledgement: "Please **read**.", release: "## Release\n\n1. First\n2. Second",
      reviewer_ids: [ users(:sam).id ], author_ids: [ @admin.id ], legal_cost: "100.25", lock_version: 0,
      lawyer_contacts: [ { name: "Alex Example", firm: "Counsel", email: "law@example.com",
        phone: "555-0100", website_url: "https://example.com/firm" } ] }
  end

  test "both draft editors place the change and review fields between the release and Save draft" do
    log_in_as assign_role(@admin, :platform_admin)
    minor = WaiverVersion.start_draft!(waiver_versions(:original), major_release: false)
    [ @draft, minor ].each do |version|
      get edit_admin_waiver_version_path(version)
      assert_select "textarea#waiver_version_description[rows='3'][required]"
      assert_select "label[for='waiver-reviewer-search']", text: "People who helped write or review"
      controls = css_select(".waiver-editor textarea, .waiver-editor input:not([type=hidden])").reject { |field| field.ancestors("template").any? }
      expected = %w[waiver_version_acknowledgement waiver_version_release waiver_version_description]
      expected << "waiver-author-search" if version.major_release?
      expected << "waiver-reviewer-search"
      if version.major_release?
        expected.concat(%w[waiver-lawyer-0-name waiver-lawyer-0-firm waiver-lawyer-0-email waiver-lawyer-0-phone
          waiver-lawyer-0-website_url waiver_version_legal_cost])
      end
      assert_equal expected + %w[waiver_version_document_uploads commit], controls.map { |control| control["id"] || control["name"] }
    end
  end

  test "lawyer contacts are optional, validated, and restricted to major versions" do
    log_in_as assign_role(@admin, :platform_admin)
    contacts = [ { name: "Counsel", email: "invalid", website_url: "javascript:alert(1)" } ]
    patch admin_waiver_version_path(@draft), params: { waiver_version: @fields.merge(lawyer_contacts: contacts) }
    assert_response :unprocessable_entity
    assert_select ".form-errors", text: /valid email address/
    assert_select ".form-errors", text: /website starting with/
    assert_select "input[value='Counsel']"
    assert_empty @draft.reload.lawyer_contacts

    contacts = [ { name: "  Counsel  ", phone: "   " }, { name: "", firm: "  " } ]
    patch admin_waiver_version_path(@draft), params: { waiver_version: @fields.merge(lawyer_contacts: contacts) }
    assert_equal [ { "name" => "Counsel" } ], @draft.reload.lawyer_contacts
    patch admin_waiver_version_path(@draft), params: { waiver_version: @fields.merge(
      lock_version: @draft.lock_version, lawyer_contacts: [ { name: "" } ]) }
    assert_empty @draft.reload.lawyer_contacts

    minor = WaiverVersion.start_draft!(waiver_versions(:original), major_release: false)
    patch admin_waiver_version_path(minor), params: { waiver_version: @fields }
    assert_redirected_to admin_waiver_version_path(minor)
    assert_empty minor.reload.lawyer_contacts
    assert_empty minor.author_snapshots
    assert_nil minor.legal_cost
  end

  test "only super admins can search active users including non-members by name or email" do
    log_in_as @admin
    person = users(:sam)
    assert_not person.member?
    get people_admin_waiver_versions_path, params: { q: person.first_name }, as: :json
    assert_response :forbidden
    assign_role(@admin, :platform_admin)
    [ person.full_name.upcase, person.email.upcase ].each do |query|
      get people_admin_waiver_versions_path, params: { q: query }, as: :json
      assert_response :success
      assert_equal [ { "id" => person.id, "name" => person.full_name, "email" => person.email } ], response.parsed_body
      assert_includes response.headers["Cache-Control"], "no-store"
    end
    person.soft_delete!
    [ person.full_name, "", "%" ].each do |query|
      get people_admin_waiver_versions_path, params: { q: query }, as: :json
      assert_empty response.parsed_body
    end
  end

  test "review credits use account names, retain earlier notes and survive deletion" do
    log_in_as assign_role(@admin, :platform_admin)
    person = users(:sam)
    @draft.update!(description: "Earlier review", reviewers: "Previous notes")
    fields = @fields.merge(lock_version: @draft.lock_version)
    patch admin_waiver_version_path(@draft), params: { waiver_version: fields.merge(reviewer_ids: [ "invalid" ]) }
    assert_response :unprocessable_entity
    assert_empty @draft.reload.reviewer_snapshots
    patch admin_waiver_version_path(@draft), params: { waiver_version: fields.merge(
      reviewer_ids: [ "", person.id, person.id ], reviewer_snapshots: [ { id: person.id, name: "Fabricated" } ]) }
    assert_redirected_to admin_waiver_version_path(@draft)
    assert_equal [ { "id" => person.id, "name" => person.full_name } ], @draft.reload.reviewer_snapshots
    post publish_admin_waiver_version_path(@draft), params: { lock_version: @draft.lock_version }
    assert @draft.reload.published?
    person.soft_delete!
    person.permanently_delete!
    get admin_waiver_version_path(@draft)
    assert_select ".waiver-version-details p.muted", text: "#{@admin.full_name} · #{@draft.published_at.getlocal("-08:00").to_fs(:long)} PST"
    assert_select "#waiver-update-reason + p", text: @fields[:description]
    assert_select ".waiver-version-details details", count: 0
    assert_select "#waiver-review-credits", text: "People who helped write or review"
    assert_select "#waiver-review-credits + ul li", text: person.full_name
    assert_select "#waiver-authors + ul li", text: @admin.full_name
    assert_select "#waiver-lawyers + ul li", text: /Alex Example · Counsel/
    assert_select "a[href='mailto:law@example.com']", text: "law@example.com"
    assert_select "a[href='https://example.com/firm'][target='_blank'][rel~='noopener']"
    assert_select ".waiver-markdown", text: /law@example.com/, count: 0
    assert_select ".waiver-attribution p", text: "Previous notes"
    assert_select ".waiver-attribution h3", count: 4
    assert_no_match(/First trip year/, response.body)
    assert_select ".waiver-publish", count: 0
  end

  test "Super Admin can save and preview a draft without exposing it to participants" do
    log_in_as assign_role(@admin, :platform_admin)
    get admin_waiver_versions_path
    assert_response :success
    assert_select "a", text: "Edit draft"
    get edit_admin_waiver_version_path(@draft)
    assert_response :success
    assert_select "textarea[required]", count: 1
    assert_select "textarea#waiver_version_acknowledgement[aria-describedby='waiver-acknowledgement-hint']"
    assert_select "#waiver-acknowledgement-hint", text: "Participants see this first, before they review and sign the full legal release."
    assert_select ".content-page-preview #waiver-acknowledgement-hint", count: 0
    post preview_admin_waiver_versions_path, params: { body: "**Hi**\n\n<script>bad()</script>" }
    assert_select "strong", text: "Hi"
    assert_select "script", count: 0
    patch admin_waiver_version_path(@draft), params: { waiver_version: @fields.merge(description: "") }
    assert_response :unprocessable_entity
    patch admin_waiver_version_path(@draft), params: { waiver_version: @fields }
    assert_redirected_to admin_waiver_version_path(@draft)
    follow_redirect!
    assert_select ".waiver-version-details h2", text: /Draft/
    assert_select ".waiver-version-details h3#waiver-update-reason", text: "Reason for update"
    assert_select "#waiver-update-reason + p", text: @fields[:description]
    assert_select ".waiver-version-details p", text: "Unpublished", count: 0
    assert_select ".waiver-panel", minimum: 3 do |panels|
      assert_select panels.first, ".waiver-publish > h3 + p",
        text: "Once published, this waiver will be used for new signatures on trips starting in 2027 and onward."
      assert_select panels.first, ".waiver-publish h3", text: "Publish v2.000"
      assert_select panels.first, "button[aria-controls='publish-waiver']", text: "Publish waiver"
      assert_select panels.first, "#publish-waiver-message", text: "Participants will sign this waiver for trips starting in 2027 and onward."
    end
    assert_select "h2", text: "Release"
    assert_select "ol li", count: 2
    assert_includes response.body, "$100.25"
    get pdf_admin_waiver_version_path(@draft)
    assert_equal "application/pdf", response.media_type
    assert response.body.start_with?("%PDF")
    assert_equal "v1.000", WaiverVersion.for_year(2027).number
    patch admin_waiver_version_path(@draft), params: { waiver_version: @fields.merge(description: "Stale") }
    assert_response :conflict
    assert_select "textarea#waiver_version_description", text: /Stale/
    assert_select "input[disabled][value=?]", "Save draft"
    assert_equal "Updated wording", @draft.reload.description
    patch admin_waiver_version_path(@draft), params: { waiver_version: @fields.merge(lock_version: 1, description: "Revised") }
    assert_equal "Revised", @draft.reload.description
    assert_equal "v2.000", @draft.number
  end

  test "Site Admin can review but cannot write and Trip Admin cannot access internal notes" do
    log_in_as @admin
    get admin_waiver_versions_path
    assert_response :success
    assert_select ".admin-nav details", text: /Backend/ do
      assert_select "a[href=?]", admin_waiver_versions_path, text: "Waiver versions"
    end
    assert_select ".admin-nav details", text: /Club/ do
      assert_select "a[href=?]", admin_waivers_path, text: "Waivers"
      assert_select "a[href=?]", admin_waiver_versions_path, count: 0
    end
    assert_select "a", text: "Edit draft", count: 0
    get admin_waiver_version_path(@draft)
    assert_response :success
    assert_select ".waiver-publish", count: 0
    patch admin_waiver_version_path(@draft), params: { waiver_version: @fields }, as: :json
    assert_response :forbidden
    post admin_waiver_versions_path, as: :json
    assert_response :forbidden
    @admin.roles = [ roles(:trip_admin) ]
    get admin_waivers_path
    assert_select "nav.admin-nav a[href=?]", admin_waiver_versions_path, count: 0
    get admin_waiver_versions_path, as: :json
    assert_response :forbidden
    get pdf_admin_waiver_version_path(@draft), as: :json
    assert_response :forbidden
  end

  test "publication timestamps use fixed PST in the history, current version and detail view" do
    travel_to Time.utc(2027, 7, 2, 7, 30)
    log_in_as assign_role(@admin, :platform_admin)
    @draft.update!(@fields)
    @draft.publish!(@admin, expected_lock: @draft.lock_version)
    timestamp = "#{@admin.full_name} · July 01, 2027 23:30 PST"
    get admin_waiver_versions_path
    assert_select "#current-waiver-version .waiver-current p", text: timestamp
    assert_select "td[data-label='Publication']", text: timestamp
    get admin_waiver_version_path(@draft)
    assert_select ".waiver-version-details p", text: timestamp
  end

  test "history shows only the newest published version as Published without changing trip year selection" do
    travel_to Time.zone.local(2026, 12, 15)
    log_in_as assign_role(@admin, :platform_admin)
    original = waiver_versions(:original)
    minor = WaiverVersion.start_draft!(original, major_release: false)
    get admin_waiver_versions_path
    assert_select "#waiver_version_#{original.id} td[data-label='Status'] .status", text: "Published"
    assert_select "#waiver_version_#{minor.id} td[data-label='Status'] .status", text: "Draft"

    minor.update!(description: "New wording")
    minor.publish!(@admin, expected_lock: minor.lock_version)
    @draft.update!(@fields)
    @draft.publish!(@admin, expected_lock: @draft.lock_version)
    get admin_waiver_versions_path
    assert_select "#current-waiver-version .status", text: "Published"
    assert_equal %w[Version Status Changes Publication Actions], css_select("thead th").map(&:text)
    assert_select "td[data-label='First trip year']", count: 0
    assert_select "#waiver_version_#{original.id} td[data-label='Status'] .archived-status", text: "Superseded"
    assert_select "tbody .status", text: "Published", count: 1
    assert_select "#waiver_version_#{minor.id} td[data-label='Status'] .status", text: "Superseded"
    assert_equal minor, WaiverVersion.for_year(2026)
    assert_equal @draft, WaiverVersion.for_year(2027)
    assert_select "#waiver_version_#{@draft.id} td[data-label='Status'] .status", text: "Published"
    get admin_waiver_version_path(original)
    assert_select ".waiver-version-details .status", text: "Superseded"
    get admin_waiver_version_path(minor)
    assert_select ".waiver-version-details .status", text: "Superseded"
    get admin_waiver_version_path(@draft)
    assert_select ".waiver-version-details .status", text: "Published"

    travel_to Time.zone.local(2027, 1, 1)
    log_in_as @admin
    get admin_waiver_versions_path
    assert_select "#waiver_version_#{minor.id} td[data-label='Status'] .status", text: "Superseded"
    assert_select "#waiver_version_#{@draft.id} td[data-label='Status'] .status", text: "Published"
    get admin_waiver_version_path(minor)
    assert_select ".waiver-version-details .status", text: "Superseded"
    assert_select ".waiver-version-details p", text: "#{@admin.full_name} · #{minor.published_at.getlocal("-08:00").to_fs(:long)} PST"
  end

  test "the publish panel lists only the fields still missing on the saved draft" do
    log_in_as assign_role(@admin, :platform_admin)
    minor = WaiverVersion.start_draft!(waiver_versions(:original), major_release: false)
    get admin_waiver_version_path(minor)
    assert_select ".waiver-publish > p", text: "Add a reason for the update before publishing."

    get admin_waiver_version_path(@draft)
    assert_select ".waiver-publish > p",
      text: "Add a reason for the update, the plain-language acknowledgment, and the full legal release before publishing."

    @draft.update!(description: "Review the new wording")
    get admin_waiver_version_path(@draft)
    assert_select ".waiver-publish > p", text: "Add the plain-language acknowledgment and the full legal release before publishing."

    @draft.update!(acknowledgement: "I understand.", release: "  ")
    get admin_waiver_version_path(@draft)
    assert_select ".waiver-publish > p", text: "Add the full legal release before publishing."
    assert_select "#publish-waiver", count: 0

    @draft.update!(acknowledgement: "", release: "Full agreement")
    get admin_waiver_version_path(@draft)
    assert_select ".waiver-publish > p", text: "Add the plain-language acknowledgment before publishing."

    @draft.update!(acknowledgement: "I understand.")
    get admin_waiver_version_path(@draft)
    assert_select ".waiver-publish > p", text: /before publishing/, count: 0
    assert_select "button[aria-controls='publish-waiver']", text: "Publish waiver"
  end

  test "publication needs both sections and the exact draft reviewed, then locks all fields" do
    log_in_as assign_role(@admin, :platform_admin)
    post publish_admin_waiver_version_path(@draft), params: { lock_version: 0 }
    assert_not @draft.reload.published?
    @draft.update!(@fields)
    post publish_admin_waiver_version_path(@draft), params: { lock_version: 0 }
    assert_not @draft.reload.published?
    post publish_admin_waiver_version_path(@draft), params: { lock_version: 1 }
    assert_redirected_to admin_waiver_version_path(@draft)
    assert @draft.reload.published?
    assert_equal @admin.id, @draft.publisher_id
    assert_equal @admin.full_name, @draft.publisher_name
    assert_raises(ActiveRecord::ReadOnlyRecord) { @draft.update!(authors: "Other") }
    original_time = @draft.reload.published_at
    post publish_admin_waiver_version_path(@draft), params: { lock_version: 1 }
    assert_equal original_time, @draft.reload.published_at
    assert_equal "v1.000", WaiverVersion.for_year(2026).number
    assert_equal "v2.000", WaiverVersion.for_year(2027).number
    post admin_waiver_versions_path, params: { base_id: @draft.id, kind: "minor" }
    minor = WaiverVersion.drafts.sole
    assert_equal "v2.001", minor.number
    assert_equal @draft.release, minor.release
    assert_equal @draft.acknowledgement, minor.acknowledgement
    assert_nil minor.legal_cost
    assert_empty minor.author_snapshots
    assert_empty minor.lawyer_contacts
    assert_nil minor.description
    post admin_waiver_versions_path, params: { base_id: @draft.id, kind: "minor" }
    assert_equal 1, WaiverVersion.drafts.count
    minor.update!(description: "Intro only", acknowledgement: "Updated")
    post publish_admin_waiver_version_path(minor), params: { lock_version: minor.lock_version }
    post admin_waiver_versions_path, params: { base_id: minor.id, kind: "major" }
    major = WaiverVersion.drafts.sole
    assert_equal "v3.000", major.number
    get edit_admin_waiver_version_path(major)
    assert_select "input[name='waiver_version[first_year]']", count: 0
    assert_equal "v2.001", WaiverVersion.for_year(2031).number
    major.update!(@fields)
    post publish_admin_waiver_version_path(major), params: { lock_version: major.lock_version }
    assert_equal "v1.000", WaiverVersion.for_year(2026).number
    assert_equal "v3.000", WaiverVersion.for_year(2031).number
  end

  test "reset summary counts each current year signer once and leaves out future-only signatures" do
    log_in_as assign_role(@admin, :platform_admin)
    signup = create_campsite_signup!(campsite: campsites(:yosemite_a), user: users(:sam))
    attach_test_waiver_to(signup).waiver.update!(waiver_year: Date.current.year + 1)
    get admin_waiver_versions_path
    assert_select "p", text: /0 participants have a valid signed waiver for this year/
    assert_no_match(/annual credit|signing credit|future year/, response.body)

    2.times { attach_test_waiver_to(signup).waiver.update!(waiver_year: Date.current.year) }
    get admin_waiver_versions_path
    assert_select "p", text: "1 participant has a valid signed waiver for this year and would be forced to re-sign at their next trip signup."

    WaiverReset.issue!(@admin, 0)
    get admin_waiver_versions_path
    assert_select "p", text: /0 participants have a valid signed waiver for this year/
    assert_nil signup.user.current_waiver_for_year(Date.current.year + 1)
  end

  test "reset is Super Admin only, preserves reservations and history, and cannot be replayed" do
    signup = create_campsite_signup!(campsite: campsites(:yosemite_a), user: users(:sam))
    copy = attach_test_waiver_to(signup).waiver
    log_in_as @admin
    post reset_admin_waiver_versions_path, params: { previous_reset: 0 }, as: :json
    assert_response :forbidden
    post publish_admin_waiver_version_path(@draft), params: { lock_version: 0 }, as: :json
    assert_response :forbidden
    assign_role(@admin, :platform_admin)
    assert_equal copy, signup.user.current_waiver_for_year(2026)
    assert_difference "WaiverReset.count", 1 do
      2.times { post reset_admin_waiver_versions_path, params: { previous_reset: 0 } }
    end
    assert_equal @admin.full_name, WaiverReset.last.admin_name
    assert_nil signup.user.current_waiver_for_year(2026)
    assert signup.reload.waiver_signed?
    assert copy.reload.document.attached?
  end

  test "publishing a new major closes the former series to new minor versions even from an old tab" do
    log_in_as assign_role(@admin, :platform_admin)
    original = waiver_versions(:original)
    minor = WaiverVersion.start_draft!(original, major_release: false)
    minor.update!(description: "Latest minor")
    minor.publish!(@admin, expected_lock: minor.lock_version)
    @draft.update!(@fields)
    @draft.publish!(@admin, expected_lock: @draft.lock_version)

    [ original, minor ].each do |version|
      get admin_waiver_version_path(version)
      assert_select "button", text: /New minor version/, count: 0
      assert_select "a[href=?]", admin_waiver_version_path(@draft), text: "View v2.000"
      assert_no_difference "WaiverVersion.count" do
        post admin_waiver_versions_path, params: { base_id: version.id, kind: "minor" }
      end
      assert_redirected_to admin_waiver_versions_path
    end

    get admin_waiver_version_path(@draft)
    assert_select "button", text: "New minor version from v2.000"
    post admin_waiver_versions_path, params: { base_id: @draft.id, kind: "minor" }
    assert_redirected_to edit_admin_waiver_version_path(WaiverVersion.find_by!(major: 2, minor: 1))
  end

  test "start a minor update from the original while the new major draft is open" do
    log_in_as assign_role(@admin, :platform_admin)
    original = waiver_versions(:original)
    [ admin_waiver_versions_path, admin_waiver_version_path(original) ].each do |path|
      get path
      assert_select "button", text: "New minor version from v1.000"
      if path == admin_waiver_versions_path
        assert_select "#current-waiver-version h2", text: "Current version"
        assert_select "#current-waiver-version button", text: "New minor version from v1.000"
      end
    end
    post admin_waiver_versions_path, params: { base_id: original.id, kind: "minor" }
    minor = WaiverVersion.drafts.find_by!(major: 1)
    assert_redirected_to edit_admin_waiver_version_path(minor)
    assert_equal "v1.001", minor.number
    assert_equal original.release, minor.release
    assert_equal original.acknowledgement, minor.acknowledgement
    get admin_waiver_version_path(original)
    assert_select "a[href=?]", edit_admin_waiver_version_path(minor), text: "Edit v1.001 draft"
    assert_not @draft.reload.published?
  end

  test "previews and saved copies recover emphasis markers left on the following line" do
    log_in_as assign_role(@admin, :platform_admin)
    text = "**Read this.\r\n**\r\nNext paragraph.\r\n\r\n*Heading\n*\nMore words."
    @draft.update!(@fields.merge(release: text))
    post preview_admin_waiver_versions_path, params: { body: text }
    assert_select "strong", text: "Read this."
    assert_select "em", text: "Heading"
    get admin_waiver_version_path(@draft)
    assert_select ".waiver-document strong", text: "Read this."
    assert_select ".waiver-document em", text: "Heading"
    assert_equal text, @draft.reload.release
    get edit_admin_waiver_version_path(@draft)
    assert_select "textarea#waiver_version_release", text: /\*\*Read this\.\*\*/
  end
end

require "test_helper"

class Admin::WaiversControllerTest < ActionDispatch::IntegrationTest
  setup do
    @signer = users(:sam)
    @signup = create_campsite_signup!(campsite: campsites(:yosemite_a), user: @signer)
    @waiver = attach_test_waiver_to(@signup).waiver
    @admin = users(:alex)
  end

  test "the directory groups copies and opens each original" do
    second = attach_test_waiver_to(@signup).waiver
    second.update!(waiver_version: waiver_versions(:original))
    log_in_as @admin
    get admin_waivers_path
    assert_response :success
    assert_select "#waiver-results th", count: 3
    assert_select ".panel-header p", text: "1 signer · 2 signed copies · All times are in Pacific time."
    assert_select "#waiver-results tbody tr", count: 1
    assert_select "tr[data-search-text*=?]", @signer.email
    assert_select "td a[href=?]", admin_user_path(@signer), text: @signer.full_name
    assert_select "dialog#waiver-pdf iframe:not([src])", count: 1
    assert_not_includes response.body, "Historical (version unknown)"
    { @waiver => @waiver.waiver_year.to_s, second => "#{second.waiver_year} · v1.000" }.each do |copy, label|
      assert_select "a[aria-controls='waiver-pdf']:not([target])[href=?]", admin_waiver_path(copy), text: label
      assert_select ".signed-copies a[href=?] + .waiver-signed-date", admin_waiver_path(copy),
        text: "Signed #{PacificTime.timestamp(copy.waiver_signed_at, :short_without_zone)}"
    end
    get admin_waiver_path(@waiver)
    assert_response :success
    assert_equal @waiver.document.download, response.body.b
  end

  test "view access includes every admin and assigned coordinator but excludes participants" do
    log_in_as @signer
    [ admin_waivers_path, admin_waiver_path(@waiver) ].each do |path|
      get path, as: :json
      assert_response :forbidden
    end
    Role.all.each do |role|
      @signer.roles = [ role ]
      get admin_waivers_path
      assert_response :success
      assert_select "td a[href=?]", admin_user_path(@signer), count: role.slug == "technical_admin" ? 0 : 1
      get admin_waiver_path(@waiver)
      assert_response :success
    end
    @signer.roles.clear
    @signup.trip.update_column(:campsite_coordinator_id, @signer.id)
    get admin_waivers_path
    assert_response :success
  end

  test "purging an account preserves original files, signer and minors without transferring credit" do
    original = @waiver.document.download
    @waiver.waiver_minors.create!(first_name: "Pat", last_name: "Lee", relationship: "child", age: 11)
    @signer.soft_delete!
    log_in_as assign_role(@admin, :platform_admin)
    delete admin_deleted_user_path(@signer)
    assert_not User.with_deleted.exists?(@signer.id)
    assert_nil @waiver.reload.user_id
    assert_equal "Pat Lee", @waiver.minors_summary
    assert @waiver.signature_image.attached?
    get admin_waivers_path
    assert_select "td", text: @signer.email
    assert_select "td a[href=?]", admin_user_path(@signer), count: 0
    get admin_waiver_path(@waiver)
    assert_equal original, response.body.b
    new_user = User.create!(email: @signer.email, first_name: "New", last_name: "Climber", password: "password")
    assert_nil new_user.current_waiver_for_year(@waiver.waiver_year)
  end

  test "backup contains originals once, retained records, a missing file report and all published versions" do
    second = attach_test_waiver_to(@signup).waiver
    missing = attach_test_waiver_to(@signup).waiver
    missing.document.blob.delete
    @signer.soft_delete!
    @signer.permanently_delete!
    log_in_as @admin
    get backup_admin_waivers_path(format: :zip)
    assert_response :success
    assert_equal "application/zip", response.media_type
    assert_includes response.headers["Cache-Control"], "no-store"
    Zip::File.open_buffer(StringIO.new(response.body)) do |zip|
      assert_empty zip.glob("versions/v2.000/*")
      assert_equal [ "versions/v1.000/Waiver v1.000.pdf" ], zip.glob("versions/**/*").map(&:name)
      pages = waiver_pdf_pages(zip.read("versions/v1.000/Waiver v1.000.pdf"))
      assert_includes pages.first, "Imported"
      assert_not_includes pages.first, "Plain-Language Acknowledgement"
      assert_includes pages.second, "Plain-Language Acknowledgement"
      assert_not_includes pages.second, "Liability Release"
      assert_includes pages.third, "Liability Release"
      assert_equal 2, zip.glob("signed/**/*.pdf").length
      rows = CSV.parse(zip.read("index.csv"), headers: true)
      assert_equal 3, rows.size
      assert_equal "missing PDF", rows.find { |row| row["record_id"] == missing.id.to_s }["status"]
      [ @waiver, second ].each do |waiver|
        row = rows.find { |entry| entry["record_id"] == waiver.id.to_s }
        assert_equal @signer.full_name, row["signer"]
        assert_equal waiver.display_type, row["type"]
        assert_equal waiver.document.download, zip.read(row["pdf_filename"])
      end
    end
    assign_role(@admin, :platform_admin)
    major = waiver_versions(:upcoming)
    major.update!(description: "Update", release: "Test", acknowledgement: "Understood", authors: "Writers",
      author_ids: [ @admin.id ], reviewer_ids: [ @admin.id ], lawyer_contacts: [ { name: "Counsel", firm: "Firm" } ], legal_cost: 125)
    major.publish!(@admin, expected_lock: 1)
    get backup_admin_waivers_path(format: :zip)
    Zip::File.open_buffer(StringIO.new(response.body)) do |zip|
      pages = waiver_pdf_pages(zip.read("versions/v2.000/Waiver v2.000.pdf"))
      assert_equal 3, pages.size
      [ "Waiver v2.000", "Published", PacificTime.timestamp(major.published_at), "Update", "Writers", @admin.full_name,
        "People who helped write or review", "Counsel", "Firm", "$125.00" ].each { |value| assert_includes pages.first, value }
      assert_not_includes pages.first, "Understood"
      assert_includes pages.second, "Understood"
      assert_not_includes pages.second, "Test"
      assert_includes pages.third, "Test"
      assert_not_includes pages.join, "Preview only"
    end
  end

  test "backup names use the signed name and Pacific month and day within the waiver year" do
    second = attach_test_waiver_to(@signup).waiver
    [ @waiver, second ].each do |copy|
      copy.update!(waiver_year: 2027, waiver_signed_at: Time.utc(2027, 1, 1, 5, 30))
    end
    other = attach_test_waiver_to(@signup).waiver
    other.update!(waiver_year: 2027, waiver_signer_name: "../Zoë / O’Neil", waiver_signed_at: Time.utc(2027, 7, 2, 7, 30))
    earlier = attach_test_waiver_to(@signup).waiver
    earlier.update!(waiver_year: 2027, waiver_signed_at: Time.utc(2026, 10, 1, 9))
    @signer.update!(first_name: "Changed")
    log_in_as @admin
    get backup_admin_waivers_path(format: :zip)
    Zip::File.open_buffer(StringIO.new(response.body)) do |zip|
      rows = CSV.parse(zip.read("index.csv").force_encoding("UTF-8"), headers: true).index_by { |row| row["record_id"] }
      names = { earlier => "Sam Lee - 10-01.pdf", @waiver => "Sam Lee - 12-31.pdf",
        second => "Sam Lee - 12-31 (2).pdf", other => "Zoë O’Neil - 07-02.pdf" }
      assert_equal names.keys.map { |copy| copy.id.to_s }, rows.keys
      assert_equal names.values.map { |name| "signed/2027/#{name}".b }, zip.glob("signed/**/*.pdf").map { |entry| entry.name.b }
      names.each do |copy, name|
        path = "signed/2027/#{name}"
        assert_equal path, rows.fetch(copy.id.to_s)["pdf_filename"]
        entry = zip.entries.find { |item| item.name.b == path.b }
        assert entry.gp_flags.anybits?(Zip::Entry::EFS)
        assert_equal copy.document.download, zip.read(entry)
      end
    end
  end

  test "only Site Admins and Super Admins see the ZIP button and can download the backup" do
    log_in_as @signer
    backup = backup_admin_waivers_path(format: :zip)
    get backup
    assert_response :forbidden
    Role.all.each do |role|
      @signer.roles = [ role ]
      allowed = [ "Site Admin", "Super Admin" ].include?(role.name)
      get admin_waivers_path
      assert_response :success
      assert_select "form[action=?] button[type=submit]", backup, text: "Backup waivers", count: allowed ? 1 : 0
      get backup
      assert_response allowed ? :success : :forbidden
      assert_equal "application/zip", response.media_type if allowed
    end
    @signer.roles.clear
    @signup.trip.update_column(:campsite_coordinator_id, @signer.id)
    get admin_waivers_path
    assert_select "form[action=?]", backup, count: 0
    get backup
    assert_response :forbidden
  end
end

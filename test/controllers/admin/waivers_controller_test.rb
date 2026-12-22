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
      assert_equal TripSignupWaiver.text, zip.read("versions/v1.000/release.md").force_encoding("UTF-8")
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
      metadata = JSON.parse(zip.read("versions/v2.000/metadata.json"))
      assert_equal "Writers", metadata["authors"]
      assert_equal [ { "name" => "Counsel", "firm" => "Firm" } ], metadata["lawyer_contacts"]
      assert_equal [ { "id" => @admin.id, "name" => @admin.full_name } ], metadata["author_snapshots"]
      assert_equal [ { "id" => @admin.id, "name" => @admin.full_name } ], metadata["reviewer_snapshots"]
      assert_equal @admin.full_name, metadata["publisher_name"]
      assert_equal 125, metadata["legal_cost"].to_f
      assert_equal "Understood", zip.read("versions/v2.000/acknowledgement.md")
    end
  end

  test "signed copy access does not grant ZIP access" do
    log_in_as @signer
    %i[trip_admin technical_admin finance_admin].each do |role|
      @signer.roles = [ roles(role) ]
      get backup_admin_waivers_path(format: :zip)
      assert_response :forbidden
      get admin_waivers_path
      assert_select "a", text: "Download ZIP", count: 0
    end
    @signer.roles.clear
    @signup.trip.update_column(:campsite_coordinator_id, @signer.id)
    get backup_admin_waivers_path(format: :zip)
    assert_response :forbidden
  end
end

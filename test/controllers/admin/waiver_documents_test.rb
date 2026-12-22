require "test_helper"

class Admin::WaiverDocumentsTest < ActionDispatch::IntegrationTest
  setup do
    @admin = assign_role(users(:alex), :platform_admin)
    log_in_as @admin
    @original = waiver_versions(:original)
    @draft = waiver_versions(:upcoming)
    @pdf = Prawn::Document.new { |pdf| pdf.text "Supporting notes" }.render
  end

  test "a Super Admin may append files to a published major or minor without changing the release" do
    minor = WaiverVersion.start_draft!(@original, major_release: false)
    minor.update!(description: "Minor changes")
    minor.publish!(@admin, expected_lock: minor.lock_version)
    [ @original, minor ].each do |version|
      before = version.reload.attributes
      get admin_waiver_version_path(version)
      assert_select "form[action=?][enctype='multipart/form-data'] input[type=file][required][multiple]", documents_admin_waiver_version_path(version)
      post documents_admin_waiver_version_path(version), params: { document_uploads: [ upload ], release: "Edit" }
      assert_redirected_to admin_waiver_version_path(version, anchor: "waiver-documents")
      document = version.supporting_documents.sole
      assert_equal @admin.id, document.uploader_id
      assert_equal @admin.full_name, document.uploader_name
      post documents_admin_waiver_version_path(version), params: { document_uploads: [ upload ],
        remove_document_ids: [ document.id ], waiver_version: { description: "Edit" } }
      assert_equal before, version.reload.attributes
      assert_equal 2, version.supporting_documents.count
      get admin_waiver_version_path(version)
      assert_select ".waiver-files a", text: "review.pdf", count: 2
      assert_select ".waiver-files input", count: 0
      get document_admin_waiver_version_path(version, document)
      assert_response :success
      assert_equal @pdf.b, response.body.b
      assert_match(/attachment/, response.headers["Content-Disposition"])
      get document_admin_waiver_version_path(@draft, document)
      assert_response :not_found
    end
  end

  test "only Super Admins upload, and only Site and Super Admins download supporting files" do
    post documents_admin_waiver_version_path(@original), params: { document_uploads: [ upload ] }
    document = @original.supporting_documents.sole
    path = document_admin_waiver_version_path(@original, document)
    @admin.roles = [ roles(:super_admin) ]
    get admin_waiver_version_path(@original)
    assert_select "a[href=?]", path, text: "review.pdf"
    assert_select "#waiver-documents input", count: 0
    get path
    assert_equal @pdf.b, response.body.b
    post documents_admin_waiver_version_path(@original), as: :json
    assert_response :forbidden
    @admin.roles = [ roles(:trip_admin) ]
    get path, as: :json
    assert_response :forbidden
    post documents_admin_waiver_version_path(@original), as: :json
    assert_response :forbidden
    assert_equal 1, @original.supporting_documents.count
  end

  test "draft file changes use the draft lock, allow removal and remain attached through publication" do
    @draft.update!(description: "Draft", acknowledgement: "Acknowledged", release: "Release")
    post documents_admin_waiver_version_path(@draft), params: { document_uploads: [ upload ] }
    assert_redirected_to edit_admin_waiver_version_path(@draft)
    lock = @draft.lock_version
    patch admin_waiver_version_path(@draft), params: { waiver_version: { lock_version: lock,
      document_uploads: [ upload, upload("notes.docx", word_file) ] } }
    assert_redirected_to admin_waiver_version_path(@draft)
    assert_equal lock + 1, @draft.reload.lock_version
    pdf, word = @draft.supporting_documents.to_a
    assert_equal "notes.docx", word.file.filename.to_s
    get edit_admin_waiver_version_path(@draft)
    assert_select "input[type=checkbox][name='waiver_version[remove_document_ids][]']", count: 2
    patch admin_waiver_version_path(@draft), params: { waiver_version: { lock_version: lock,
      document_uploads: [ upload ], remove_document_ids: [ word.id ] } }
    assert_response :conflict
    assert_equal [ pdf, word ], @draft.supporting_documents.reload.to_a
    patch admin_waiver_version_path(@draft), params: { waiver_version: {
      lock_version: @draft.lock_version, remove_document_ids: [ pdf.id ] } }
    assert_redirected_to admin_waiver_version_path(@draft)
    assert_equal word, @draft.reload.supporting_documents.sole
    @draft.publish!(@admin, expected_lock: @draft.lock_version)
    assert_equal word, @draft.reload.supporting_documents.sole
  end

  test "empty, invalid and oversized uploads cannot save part of a batch or change a draft" do
    [ [], [ "a-blob-id" ], [ upload, upload("fake.pdf", "plain text") ],
      [ upload("fake.docx", @pdf) ], [ upload("large.pdf", @pdf + "x" * 10.megabytes) ] ].each do |uploads|
      assert_no_difference "WaiverSupportingDocument.count" do
        post documents_admin_waiver_version_path(@original), params: { document_uploads: uploads }
        assert flash[:alert].present?
      end
    end
    patch admin_waiver_version_path(@draft), params: { waiver_version: {
      description: "Changed", lock_version: 0, document_uploads: [ upload("notes.exe", @pdf) ] } }
    assert_response :unprocessable_entity
    assert_select ".form-errors", text: /PDF or Word/
    assert_nil @draft.reload.description
  end

  test "ZIP keeps duplicate names distinct with their upload history and excludes drafts" do
    post documents_admin_waiver_version_path(@original), params: { document_uploads: [ upload, upload ] }
    patch admin_waiver_version_path(@draft), params: { waiver_version: {
      description: "Changed", lock_version: 0, document_uploads: [ upload("draft.pdf") ] } }
    assert_equal 1, @draft.supporting_documents.count
    get backup_admin_waivers_path(format: :zip)
    assert_response :success
    Zip::File.open_buffer(StringIO.new(response.body)) do |zip|
      assert_empty zip.glob("versions/v2.000/*")
      pages = waiver_pdf_pages(zip.read("versions/v1.000/Waiver v1.000.pdf"))
      documents = zip.glob("versions/v1.000/supporting_documents/*")
      assert_equal 2, documents.map(&:name).uniq.size
      assert_equal 2, pages.join.scan("Included").size
      assert_includes pages.first, @admin.full_name
      documents.each do |entry|
        assert_includes pages.first, File.basename(entry.name)
        assert_equal @pdf.b, zip.read(entry).b
      end
    end
  end

  private

  def upload(name = "review.pdf", bytes = @pdf)
    Rack::Test::UploadedFile.new(StringIO.new(bytes), Marcel::MimeType.for(name: name), true, original_filename: name)
  end

  def word_file
    Zip::OutputStream.write_buffer do |zip|
      zip.put_next_entry("[Content_Types].xml")
      zip.write("<Types/>")
      zip.put_next_entry("word/document.xml")
      zip.write("<document/>")
    end.string
  end
end

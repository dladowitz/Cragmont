require "test_helper"

class HowTosControllerTest < ActionDispatch::IntegrationTest
  setup do
    @member = guide("Member task", [ "Member" ])
    @guest = guide("Guest task", [ "Non-member" ])
    @draft = guide("Draft task", [], published: false)
    @internal = guide("Internal task", [ "Trip admin" ], public_guide: false)
  end

  test "audience labels never filter public results or articles" do
    2.times do
      get how_tos_path
      assert_response :success
      assert_select "h1", "How-To Articles"
      assert_select "title", "How-To Articles | Cragmont Climbing Club"
      assert_select ".panel-header p.muted", "Step-by-step guides for Cragmont users."
      assert_select "article", count: 2
      assert_select "article p", count: 0
      assert_select "main a", text: "Manage public articles", count: 0
      get how_tos_path(q: "rope"), xhr: true
      assert_select "article", count: 2
      assert_select "article p", count: 0
      assert_select "form", count: 0
      get how_tos_path(q: "internal"), xhr: true
      assert_select "article", count: 0
      [ @member, @guest ].each do |article|
        get how_to_path(article)
        assert_response :success
        assert_select "h1", article.content["title"]
        assert_select "main form, main a[href^='/admin']", count: 0
        assert_select "main a[href=?]", how_tos_path, text: "All articles", count: 2
        assert_select "#how-to-audience", text: "Applies to"
        assert_select ".how-to-role-options input[disabled]", count: 2
        assert_select ".how-to-role-options label:has(input[checked])", text: article.content["permissions"].first, count: 1
        path = image_how_to_path(article, article.images.first)
        assert_select "button img[src=?]", path
        get path
        assert_response :success
        assert_equal "image/png", response.media_type
        assert_equal article.images.first.image_bytes, response.body.b
      end
      log_in_as users(:sam)
    end
  end

  test "attachments remain behind article routes and an unavailable file fails closed" do
    image = @guest.images.first
    path = image_how_to_path(@guest, image)
    png = image.image_bytes
    StoreHowToImageJob.perform_now(image.id)
    assert_nil image.reload.png
    get path
    assert_response :success
    assert_equal png, response.body.b
    assert_includes response.headers["Cache-Control"], "no-store"
    image.screenshot.blob.delete
    get path
    assert_response :service_unavailable
    @guest.move_to_draft!(version: @guest.lock_version)
    get path
    assert_response :not_found
  end

  test "private, detached and mismatched screenshots are never served" do
    @member.move_to_draft!(version: @member.lock_version)
    [ @internal, @draft, @member ].each do |article|
      get how_to_path(article)
      assert_response :not_found
      get image_how_to_path(article, article.images.first)
      assert_response :not_found
      get image_how_to_path(@guest, article.images.first)
      assert_response :not_found
    end
    get image_how_to_path(@guest, @guest.attach_screenshot(@guest.images.first.image_bytes))
    assert_response :not_found
  end

  test "visitors and ordinary members cannot manage public articles" do
    2.times do
      [ admin_how_tos_path(section: "public"), new_admin_how_to_path(section: "public"),
        edit_admin_how_to_path(@guest), preview_admin_how_to_path(@draft),
        image_admin_how_to_path(@draft, @draft.images.first) ].each do |path|
        get path
        assert_response :redirect
      end
      post publish_admin_how_to_path(@draft), params: { version: @draft.lock_version }
      assert_response :redirect
      patch admin_how_to_path(@guest), params: { how_to: { title: "Modified" } }
      assert_response :redirect
      assert_equal "Guest task", @guest.reload.content["title"]
      log_in_as users(:sam)
    end
  end

  test "internal articles have no public view action even when published" do
    log_in_as users(:alex)
    get admin_how_to_path(@internal)
    assert_response :success
    assert_select "a", text: "View article", count: 0
  end

  test "public drafts require a valid audience to publish and copies stay public drafts" do
    log_in_as users(:alex)
    get admin_how_tos_path
    assert_select "article", count: 1
    get admin_how_tos_path(section: "public")
    assert_select "h1", "Public How-To Articles"
    assert_select "h2", "Public How-To Articles"
    get admin_how_tos_path(section: "public", q: "rope"), xhr: true
    assert_select "article", count: 3
    post publish_admin_how_to_path(@draft), params: { version: @draft.lock_version }
    assert_not @draft.reload.published?
    assert_match "Non-member", flash[:alert]
    assert_not @guest.update(content: @guest.content.merge("permissions" => HowTo::ROLES))
    post duplicate_admin_how_to_path(@member)
    copy = HowTo.last
    assert copy.public_guide?
    assert_not copy.published?
    assert_equal [ "Member" ], copy.content["permissions"]
    assert_not_equal @member.images.first.id, copy.images.first.id
  end

  test "public PDF downloads only include published public articles and their screenshots" do
    get how_to_path(@member)
    assert_select "a[href=?][data-turbo=false]", download_how_to_path(@member), text: "Download PDF", count: 2
    get download_how_to_path(@member)
    assert_download "member-task.pdf"
    assert_includes response.body, "/Subtype /Image"
    @member.move_to_draft!(version: @member.lock_version)

    [ @internal, @draft, @member ].each do |article|
      get download_how_to_path(article)
      assert_response :not_found
    end
  end

  test "admin PDF downloads protect internal, public management and draft copies" do
    2.times do
      [ @internal, @draft, @member ].each do |article|
        get download_admin_how_to_path(article)
        assert_response :redirect
      end
      log_in_as users(:sam)
    end
  end

  test "admins can download internal articles and draft previews with descriptive filenames" do
    log_in_as users(:alex)
    [ [ @internal, "internal-task.pdf" ], [ @draft, "draft-task-draft.pdf" ], [ @member, "member-task.pdf" ] ].each do |article, filename|
      get article.published? ? admin_how_to_path(article) : preview_admin_how_to_path(article)
      assert_select ".actions a[href=?]", download_admin_how_to_path(article), text: "Download PDF"
      get download_admin_how_to_path(article)
      assert_download filename
    end
  end

  private

  def assert_download(filename)
    assert_response :success
    assert_equal "application/pdf", response.media_type
    assert_includes response.headers["Content-Disposition"], %(attachment; filename="#{filename}")
    assert_includes response.headers["Cache-Control"], "no-store"
    assert response.body.start_with?("%PDF-")
    assert response.body.rstrip.end_with?("%%EOF")
  end

  def guide(title, roles, public_guide: true, published: true)
    article = HowTo.new(public_guide: public_guide)
    file = file_fixture_upload("how_tos/site.png", "image/png")
    article.save_content!(title: title, permissions: roles, steps: [ { text: "Check the rope", upload: file } ], version: 0)
    article.publish!(version: article.lock_version) if published
    article
  end
end

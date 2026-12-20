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
      assert_select "h1", "Public How-To Articles"
      assert_select ".panel-header p.muted", "Step-by-step articles for members and non-members using the Cragmont website."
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
        assert_select "main a[href=?]", how_tos_path, text: "Back to all articles", count: 2
        assert_select "#how-to-audience", text: "Applies to"
        assert_select ".how-to-role-options input[disabled]", count: 2
        assert_select ".how-to-role-options label:has(input[checked])", text: article.content["permissions"].first, count: 1
        path = image_how_to_path(article, article.images.first)
        assert_select "button img[src=?]", path
        get path
        assert_response :success
        assert_equal "image/png", response.media_type
        assert_equal article.images.first.png, response.body.b
      end
      log_in_as users(:sam)
    end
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
    get image_how_to_path(@guest, @guest.images.create!(png: @guest.images.first.png))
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

  private

  def guide(title, roles, public_guide: true, published: true)
    article = HowTo.new(public_guide: public_guide)
    file = file_fixture_upload("how_tos/site.png", "image/png")
    article.save_content!(title: title, permissions: roles, steps: [ { text: "Check the rope", upload: file } ], version: 0)
    article.publish!(version: article.lock_version) if published
    article
  end
end

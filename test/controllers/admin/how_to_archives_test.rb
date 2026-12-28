require "test_helper"

class Admin::HowToArchivesTest < ActionDispatch::IntegrationTest
  setup do
    @guide = HowTo.new(public_guide: true)
    @guide.save_content!(title: "Safety", permissions: [ "Member" ], version: 0, steps: [ { text: "Desktop" } ],
      mobile_steps: [ { text: "Phone", upload: StringIO.new(file_fixture("how_tos/site.png").binread) } ])
    @guide.publish!(version: @guide.lock_version)
    @image = @guide.images.sole
  end

  test "only archived articles can be deleted and public resources are withdrawn until republished" do
    log_in_as users(:alex)
    delete admin_how_to_path(@guide), params: { version: @guide.lock_version }
    assert_response :not_found
    original = @guide.content
    post archive_admin_how_to_path(@guide), params: { version: @guide.lock_version }
    assert_redirected_to admin_how_tos_path(section: "public")
    assert @guide.reload.archived?
    assert_not @guide.published?
    [ how_to_path(@guide), download_how_to_path(@guide), image_how_to_path(@guide, @image), edit_admin_how_to_path(@guide) ].each do |path|
      get path
      assert_response :not_found
    end
    version = @guide.lock_version
    post publish_admin_how_to_path(@guide), params: { version: version }
    assert_response :not_found
    get admin_how_tos_path(section: "public", archived: 1, q: "Phone")
    assert_select "article h3", text: "Safety"
    post restore_admin_how_to_path(@guide), params: { version: version }
    assert_equal "Draft", @guide.reload.status
    assert_equal original, @guide.content
    assert @image.reload.screenshot.attached?
    post archive_admin_how_to_path(@guide), params: { version: @guide.lock_version }
    delete admin_how_to_path(@guide), params: { version: version }
    assert @guide.reload.archived?
    delete admin_how_to_path(@guide), params: { version: @guide.lock_version }
    assert_not HowTo.exists?(@guide.id)
    assert_not HowToImage.exists?(@image.id)
  end

  test "visitors cannot change article lifecycle" do
    post archive_admin_how_to_path(@guide), params: { version: @guide.lock_version }
    assert_redirected_to new_session_path
    assert @guide.reload.published?
  end
end

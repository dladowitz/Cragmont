require "test_helper"

class Admin::HowTosControllerTest < ActionDispatch::IntegrationTest
  setup do
    @how_to = HowTo.new
    @how_to.save_content!(title: "Old", permissions: [ "Trip admin" ], version: 0,
      steps: [ { text: "Choose a campsite", upload: file_fixture_upload(Rails.root.join("test/fixtures/files/how_tos/site.png"), "image/png") } ])
    @image = image_admin_how_to_path(@how_to, @how_to.images.first)
  end

  test "combined originals stay out of search and redirect to the shared draft" do
    log_in_as users(:alex)
    original = @how_to.duplicate_as_draft!
    original.update!(content: original.content.merge("combined_into" => @how_to.id))
    assert_not_includes HowTo.search("Old"), original
    get edit_admin_how_to_path(original)
    assert_redirected_to edit_admin_how_to_path(@how_to)
    get preview_admin_how_to_path(original)
    assert_redirected_to preview_admin_how_to_path(@how_to)
  end

  test "How-To uses one hyphenated path for the index, articles and screenshots" do
    assert_equal "/admin/how-to", admin_how_tos_path
    assert_equal "/admin/how-to/#{@how_to.id}/preview", preview_admin_how_to_path(@how_to)
    assert_equal "/admin/how-to/#{@how_to.id}/images/#{@how_to.images.first.id}", @image
    assert_equal @how_to, @how_to.images.first.how_to
    log_in_as users(:alex)
    get admin_how_tos_path
    assert_select "h1", text: "Admin How-To Articles"
    assert_select "h2", text: "Admin How-To Articles"
    assert_select "article h3 a[href=?]", preview_admin_how_to_path(@how_to), text: "Old"
    assert_select "article a[href=?]", edit_admin_how_to_path(@how_to), text: "Edit"
    assert_select "article a", text: "Preview draft", count: 0
    assert_select ".panel-header p.muted", text: "How-To articles on using the Admin functions on this website"
    assert_select "a[aria-current=page]", text: "Admin Articles"
  end

  test "new and existing articles explain role selections and screenshot privacy" do
    log_in_as users(:alex)
    [ new_admin_how_to_path, edit_admin_how_to_path(@how_to) ].each do |path|
      get path
      assert_select ".how-to-roles legend", text: /Permissions needed/
      assert_select ".how-to-roles legend + p", text: "Roles allowed to do this work"
      assert_select ".how-to-roles p.muted", text: "These checkboxes tell readers which roles can perform the task. They don’t change permissions on any page."
      assert_select ".how-to-note > strong", text: "Screenshots help with clarity"
      assert_select ".how-to-note > strong + p.muted", text: "Paste a screenshot into a step or choose a PNG or JPEG up to 8 MB. Remove personal information."
    end
  end

  test "admin-only attachments stay private and keep their original image path" do
    image = @how_to.images.first
    png = image.image_bytes
    StoreHowToImageJob.perform_now(image.id)
    get @image
    assert_redirected_to new_session_path
    log_in_as users(:alex)
    get @image
    assert_response :success
    assert_equal png, response.body.b
    assert_includes response.headers["Cache-Control"], "no-store"
  end

  test "anonymous and ordinary members cannot access articles or images" do
    2.times do
      [ admin_how_tos_path, preview_admin_how_to_path(@how_to), edit_admin_how_to_path(@how_to), @image ].each do |path|
        get path
        assert_response :redirect
      end
      assert_no_difference "HowTo.count" do
        post duplicate_admin_how_to_path(@how_to)
        assert_response :redirect
      end
      post publish_admin_how_to_path(@how_to), params: { version: 0 }
      assert_not @how_to.reload.published?
      log_in_as users(:sam)
    end
  end

  test "coordinator saves keep the current status and immediately update published content" do
    trips(:yosemite).update!(campsite_coordinator: users(:sam))
    log_in_as users(:sam)
    original = @how_to.content
    assert_not @how_to.published?
    2.times do |i|
      post publish_admin_how_to_path(@how_to), params: { version: @how_to.lock_version, how_to: { title: "Ignored" } }
      assert_redirected_to admin_how_to_path(@how_to)
      assert_equal original, @how_to.reload.content
      assert @how_to.published?
      2.times do |j|
        title = "Article #{i} #{j}"
        patch admin_how_to_path(@how_to), params: { how_to: { title: title, published: false,
          permissions: [ "Trip admin" ], version: @how_to.lock_version,
          steps: { "0" => { text: "Review fees", image_id: @how_to.images.first.id } } } }
        assert_redirected_to admin_how_to_path(@how_to)
        assert @how_to.reload.published?
        get admin_how_to_path(@how_to)
        assert_select "h2", text: title
        assert_select "img[src=?]", @image
        assert_select "button", text: "Set to draft", count: 0
        get admin_how_tos_path(q: "FEES")
        assert_select "article h3 a[href=?]", admin_how_to_path(@how_to), text: title
        assert_select "article .status", text: "Published"
      end
      original = @how_to.content
      post move_to_draft_admin_how_to_path(@how_to), params: { version: @how_to.lock_version }
      assert_redirected_to preview_admin_how_to_path(@how_to)
      assert_not @how_to.reload.published?
      assert_equal original, @how_to.content
      get @image
      assert_response :success
      assert_match "no-store", response.headers["Cache-Control"]
    end
  end

  test "stale status requests and blank published permissions cannot change the article" do
    log_in_as users(:alex)
    old_version = @how_to.lock_version
    @how_to.publish!(version: old_version)
    post move_to_draft_admin_how_to_path(@how_to), params: { version: old_version }
    assert @how_to.reload.published?
    patch admin_how_to_path(@how_to), params: { how_to: { title: "New", permissions: [],
      version: @how_to.lock_version, steps: { "0" => { text: "Review" } } } }
    assert_response :unprocessable_entity
    assert_equal "Old", @how_to.reload.content["title"]
    assert @how_to.published?
    assert_equal 1, @how_to.images.count
  end

  test "unknown roles cannot be saved and previous content is not searchable after replacement" do
    log_in_as users(:alex)
    patch admin_how_to_path(@how_to), params: { how_to: { title: "Invalid", permissions: [ "Anyone" ],
      version: @how_to.lock_version, steps: { "0" => { text: "Review" } } } }
    assert_response :unprocessable_entity
    assert_equal "Old", @how_to.reload.content["title"]
    @how_to.publish!(version: @how_to.lock_version)
    @how_to.save_content!(title: "New", permissions: [ "Finance admin" ], version: @how_to.lock_version,
      steps: [ { text: "New notes", upload: file_fixture_upload(Rails.root.join("test/fixtures/files/how_tos/no.png"), "image/png") } ])
    get admin_how_tos_path(q: "Choose a campsite")
    assert_select "article", count: 0
    get admin_how_to_path(@how_to)
    assert_select "img[src=?]", @image, count: 0
    assert_select "img[src=?]", image_admin_how_to_path(@how_to, @how_to.images.reload.sole)
    assert_select ".how-to-role-options label:has(input[disabled][checked])", text: "Finance admin"
  end

  test "safe Markdown in the list, preview and reader keeps editable source" do
    log_in_as users(:alex)
    title = "**Camping** [tips](https://example.com)"
    source = <<~MD.strip
      In **Admin → Trips**, select **Add Participant**. A → B

      # **Packing**
      - Bring *water*
      - Read [**details**](https://example.com/info)

      > Check `space` first.

      [bad](javascript:alert(1)) [unsafe](data:text/html,test)
      ![pixel](https://example.com/pixel)

      <script>alert(1)</script>
    MD
    @how_to.save_content!(title: title, permissions: [ "Trip admin" ], version: @how_to.lock_version,
      steps: [ { text: source, image_id: @how_to.images.first.id } ])
    get admin_how_tos_path
    assert_select "article h3 a strong", text: "Camping"
    assert_select "article a", count: 2
    get edit_admin_how_to_path(@how_to)
    assert_select "textarea#how_to_title", text: title
    assert_select "textarea[name='how_to[steps][0][text]']" do |nodes|
      assert_equal source, nodes.first.text.strip
    end
    assert_select "textarea[name$='[alt]']", count: 0
    [ preview_admin_how_to_path(@how_to), admin_how_to_path(@how_to) ].each_with_index do |path, index|
      @how_to.publish!(version: @how_to.lock_version) if index == 1
      get path
      assert_select "main h2 strong", text: "Camping"
      assert_select "main h2 a, main h1, main script, .how-to-copy img", count: 0
      assert_select ".how-to-copy p strong", text: "Admin → Trips"
      assert_select ".how-to-copy p strong", text: "Add Participant"
      assert_select ".how-to-copy strong", text: "A → B", count: 0
      assert_select ".how-to-copy a strong", text: "details"
      assert_select ".how-to-copy h4 strong", text: "Packing"
      assert_select ".how-to-copy li em", text: "water"
      assert_select ".how-to-copy blockquote code", text: "space"
      assert_select ".how-to-copy a[href]", count: 1
      assert_select ".how-to-copy a[href='https://example.com/info'][rel='noopener noreferrer']"
      assert_select "figcaption, .how-to-figure", count: 0
      assert_select ".how-to-viewer img[alt='Screenshot for Step 1']", count: 2
      assert_select ".how-to-screenshot[aria-label='Enlarge screenshot for Step 1']"
    end
  end

  test "high resolution screenshot warning identifies the step and distinguishes file size" do
    log_in_as users(:alex)
    bytes = Vips::Image.black(6000, 4000).pngsave_buffer
    upload = Rack::Test::UploadedFile.new(StringIO.new(bytes), "image/png", true, original_filename: "wide.png")
    data = { title: "Route", version: @how_to.lock_version, permissions: [ "Site Admin" ],
      steps: { "0" => { text: "First" }, "1" => { text: "Second", upload: upload } } }
    patch admin_how_to_path(@how_to), params: { intent: "save_as_draft", how_to: data }
    assert_response :unprocessable_entity
    message = response.parsed_body.fetch("error")
    assert_includes message, "Step 2"
    assert_includes message, "within the 8 MB limit"
    assert_includes message, "resolution (6000 × 4000 pixels) exceeds 20 megapixels"
  end

  test "uploaded screenshots retain their full pixel dimensions" do
    bytes = Vips::Image.black(2100, 40).pngsave_buffer
    encoded = HowToImage.encode(StringIO.new(bytes))
    assert_equal 2100, Vips::Image.new_from_buffer(encoded, "").width
  end

  test "draft save rolls back replacement screenshots on invalid roles and rejects stale edits" do
    log_in_as users(:alex)
    @how_to.publish!(version: @how_to.lock_version)
    before = @how_to.attributes.deep_dup
    original_image = @how_to.images.sole.id
    data = { title: "Private", version: @how_to.lock_version, permissions: [ "Invalid" ],
      steps: { "0" => { text: "Changed", image_id: original_image,
        upload: file_fixture_upload(Rails.root.join("test/fixtures/files/how_tos/no.png"), "image/png") } } }
    patch admin_how_to_path(@how_to), params: { intent: "save_as_draft", how_to: data }
    assert_response :unprocessable_entity
    assert_equal before, @how_to.reload.attributes
    assert_equal original_image, @how_to.images.sole.id
    data[:permissions] = [ "Site Admin" ]
    data[:steps]["0"] = { text: "Changed", image_id: original_image, remove: "1" }
    patch admin_how_to_path(@how_to), params: { intent: "save_as_draft", how_to: data.merge(version: -1) }
    assert_response :conflict
    assert_equal before, @how_to.reload.attributes
    assert_equal original_image, @how_to.images.sole.id
    patch admin_how_to_path(@how_to), params: { intent: "save_as_draft", how_to: data }
    assert_response :success
    assert_not @how_to.reload.published?
    assert_equal [ "Site Admin" ], @how_to.content["permissions"]
    assert_empty @how_to.images
    get admin_how_to_path(@how_to)
    assert_response :not_found
  end

  test "a coordinator can duplicate drafts and published articles with independent screenshots" do
    trips(:yosemite).update!(campsite_coordinator: users(:sam))
    log_in_as users(:sam)
    @how_to.save_content!(title: "**Campsite** tips", permissions: [ "Trip admin", "Site Admin" ], version: @how_to.lock_version,
      steps: [ { text: "**First**", image_id: @how_to.images.sole.id }, { text: "Next" },
        { text: "[Last](https://example.com)", upload: file_fixture_upload(Rails.root.join("test/fixtures/files/how_tos/no.png"), "image/png") } ])
    2.times do |index|
      @how_to.publish!(version: @how_to.lock_version) if index == 1
      before = @how_to.reload.attributes.deep_dup
      originals = @how_to.images.order(:id).map { |image| [ image.id, image.image_bytes ] }
      assert_difference({ "HowTo.count" => 1, "HowToImage.count" => 2 }) do
        post duplicate_admin_how_to_path(@how_to)
      end
      copy = HowTo.last
      assert_redirected_to edit_admin_how_to_path(copy)
      assert_not copy.published?
      assert_equal "Copy of **Campsite** tips", copy.content["title"]
      assert_equal @how_to.content["permissions"], copy.content["permissions"]
      assert_equal @how_to.content["steps"].pluck("text"), copy.content["steps"].pluck("text")
      ids = copy.content["steps"].pluck("image_id")
      assert_nil ids.second
      assert_empty ids.compact & originals.map(&:first)
      assert_equal originals.map(&:last), ids.compact.map { |id| copy.images.find(id).image_bytes }
      copy.save_content!(title: "Changed", permissions: [], steps: [ { text: "Different" } ], version: copy.lock_version)
      assert_empty copy.images.reload
      assert_equal before, @how_to.reload.attributes
      assert_equal originals, @how_to.images.order(:id).map { |image| [ image.id, image.image_bytes ] }
    end
  end

  test "an unavailable screenshot rolls back the draft and earlier image copies" do
    log_in_as users(:alex)
    @how_to.content["steps"] << { "text" => "Missing", "image_id" => -1 }
    @how_to.save!
    assert_no_difference [ "HowTo.count", "HowToImage.count" ] do
      post duplicate_admin_how_to_path(@how_to)
    end
    assert_redirected_to preview_admin_how_to_path(@how_to)
    assert_match "No draft was created", flash[:alert]
  end

  test "missing permissions block publication" do
    log_in_as users(:alex)
    @how_to.update!(content: @how_to.content.except("permissions"))
    post publish_admin_how_to_path(@how_to), params: { version: @how_to.lock_version }
    assert_redirected_to edit_admin_how_to_path(@how_to)
    assert_not @how_to.reload.published?
  end
end

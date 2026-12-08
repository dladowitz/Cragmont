require "application_system_test_case"

class TripReportsTest < ApplicationSystemTestCase
  setup do
    @old_forgery_protection = ActionController::Base.allow_forgery_protection
    ActionController::Base.allow_forgery_protection = true
    @trip = trips(:yosemite)
    @trip.update!(campsite_coordinator: users(:sam), auto_trip_report: true,
      start_date: 3.weeks.ago.to_date, end_date: 2.weeks.ago.to_date,
      photo_album_url: "https://photos.app.goo.gl/sample")
    visit new_session_path
    fill_in "Email", with: users(:sam).email
    fill_in "Password", with: "password"
    click_button "Log in", exact: true
    assert_selector ".account-nav"
    visit new_admin_trip_report_path(trip_id: @trip.id)
  end

  teardown do
    ActionController::Base.allow_forgery_protection = @old_forgery_protection
    page.driver.browser.manage.window.resize_to(1400, 1000)
  end

  test "coordinator autosaves previews and publishes without leaking draft changes" do
    fill_in "Story (optional)", with: "A brilliant day on granite."
    assert_selector "[data-report-editor-target='status']", text: "Saved at", wait: 5
    report = TripReport.find_by!(trip: @trip)
    assert_empty report.public_payload["body"]

    [ [ 1440, 900 ], [ 768, 1024 ], [ 717, 512 ], [ 390, 844 ], [ 344, 882 ] ].each do |width, height|
      page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: width, height: height, deviceScaleFactor: 1, mobile: width < 901)
      assert_operator page.evaluate_script("document.documentElement.scrollWidth - innerWidth"), :<=, 0
      assert_link @trip.name, href: admin_trip_path(@trip)
      assert_no_field "Title"
      assert_no_field "Trip date"
      assert_no_field "End date"
      assert_no_field "Trip type"
      byline = find_field("Written by (optional)").native.rect
      album = find_field("Google Photos album link (optional)").find(:xpath, "..").native.rect
      assert_in_delta 18, album.y - byline.y - byline.height, 1
      if width <= 900
        field = find_field("Story (optional)").native.rect
        [ ".report-editor-navigation", ".report-editor-tabs" ].each do |selector|
          row = find(selector)
          buttons = row.all(".button", count: 2)
          assert_in_delta field.x, buttons.first.native.rect.x, 1
          assert_in_delta field.x + field.width, buttons.last.native.rect.x + buttons.last.native.rect.width, 1
          assert_in_delta buttons.first.native.rect.width, buttons.last.native.rect.width, 1
          assert_in_delta buttons.first.native.rect.y, buttons.last.native.rect.y, 1
        end
        find(".report-editor").evaluate_script("this.scrollIntoView({block: 'start', behavior: 'instant'})")
        save_screenshot(Rails.root.join("tmp/screenshots/report-editor-buttons-#{width}.png"))
        actions = all(".report-editor-actions > .button", count: 4)
        actions.each_slice(2) do |pair|
          assert_in_delta field.x, pair.first.native.rect.x, 1
          assert_in_delta field.x + field.width, pair.last.native.rect.x + pair.last.native.rect.width, 1
          assert_in_delta pair.first.native.rect.width, pair.last.native.rect.width, 1
          assert_in_delta pair.first.native.rect.y, pair.last.native.rect.y, 1
        end
        find(".report-editor-actions").evaluate_script("this.scrollIntoView({block: 'center', behavior: 'instant'})")
        save_screenshot(Rails.root.join("tmp/screenshots/report-editor-footer-#{width}.png"))
        find_button("Preview", exact: true).send_keys(:enter)
        assert_selector ".report-preview", text: "A brilliant day on granite.", wait: 5
        assert_no_selector ".report-write"
        find_button("Write", exact: true).send_keys(:enter)
      end
      assert_selector "textarea"
    end
    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
    click_button "Publish report", exact: true
    assert_current_path trip_reports_path
    find("#report-#{report.id} .report-read-link").click
    assert_current_path trip_report_path(report)
    assert_selector ".club-report", text: report.reload.public_payload["body"]
    visit trip_path(@trip)
    [ 390, 344 ].each do |width|
      page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: width, height: 844, deviceScaleFactor: 1, mobile: true)
      row = find(".trip-report-actions")
      buttons = row.all(".button", count: 2)
      assert_in_delta row.native.rect.x, buttons.first.native.rect.x, 1
      assert_in_delta row.native.rect.x + row.native.rect.width, buttons.last.native.rect.x + buttons.last.native.rect.width, 1
      assert_in_delta buttons.first.native.rect.width, buttons.last.native.rect.width, 1
      assert_in_delta buttons.first.native.rect.y, buttons.last.native.rect.y, 1
      row.evaluate_script("this.scrollIntoView({block: 'center', behavior: 'instant'})")
      save_screenshot(Rails.root.join("tmp/screenshots/trip-report-actions-#{width}.png"))
    end
    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
    visit edit_admin_trip_report_path(report)
    assert_equal "A brilliant day on granite.", report.reload.public_payload["body"]
    fill_in "Story (optional)", with: "Unfinished edits are private."
    click_button "Save draft", exact: true
    assert_selector "[data-report-editor-target='publication']", text: "unpublished changes"
    assert_equal "A brilliant day on granite.", report.reload.public_payload["body"]
    visit current_path
    assert_field "Story (optional)", with: "Unfinished edits are private."
    accept_confirm { click_button "Hide report", exact: true }
    assert_selector "[data-report-editor-target='status']", text: "Report hidden"
    assert_nil report.reload.public_payload
  ensure
    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
  end

  test "preview leaves clean reports unchanged and saves pending edits" do
    report = TripReport.for_trip(@trip)
    report.save_draft!({ body: "Original story." }, version: 0, actor: users(:alex))
    visit edit_admin_trip_report_path(report)
    page.driver.browser.manage.window.resize_to(390, 844)

    original = report.attributes
    click_button "Preview", exact: true
    assert_selector ".report-preview", text: "Original story."
    assert_selector "[data-report-editor-target='status']", text: "Drafts are private."
    assert_equal original, report.reload.attributes

    click_button "Write", exact: true
    fill_in "Story (optional)", with: "New private draft."
    click_button "Preview", exact: true
    assert_selector ".report-preview", text: "New private draft."
    assert_selector "[data-report-editor-target='status']", text: "Saved at"
    assert_equal "New private draft.", report.reload.draft["body"]
    assert_empty report.public_payload["body"]
  end

  test "preview initializes an untouched new linked report" do
    visit trip_reports_path
    within "#report-trip-#{@trip.id}" do
      click_link "Edit report", exact: true
    end
    page.driver.browser.manage.window.resize_to(390, 844)
    assert_difference "TripReport.count", 1 do
      click_button "Preview", exact: true
      assert_selector ".report-preview", text: @trip.name
      assert_selector "[data-report-editor-target='status']", text: "Saved at"
    end
    assert_current_path edit_admin_trip_report_path(TripReport.find_by!(trip: @trip), return_to: trip_reports_path)
    page.refresh
    click_link "Cancel", exact: true
    assert_current_path trip_reports_path
  end

  test "existing photos and conflict handling remain available without new uploads" do
    report = TripReport.for_trip(@trip)
    report.save!
    uploads = %w[2026-08-14-tuolumne.jpg 2026-08-22-snowshed-tahoe.jpg].map do |name|
      Rack::Test::UploadedFile.new(Rails.root.join("app/assets/images/trip-reports", name), "image/jpeg")
    end
    report.add_photos!(uploads, version: report.lock_version, actor: users(:sam))
    visit edit_admin_trip_report_path(report)
    assert_no_selector "input[type='file']"
    assert_selector ".report-edit-photo", count: 2, wait: 10
    rows = all(".report-edit-photo")
    first_id = rows.first["data-photo-id"]
    second_id = rows.last["data-photo-id"]
    rows.last.fill_in "Caption / image description", with: "Granite slabs"
    rows.last.find_button("Move to first", exact: true).send_keys(:enter)
    assert_selector ".report-edit-photo:first-child[data-photo-id='#{second_id}']"
    click_button "Save draft", exact: true
    assert_selector "[data-report-editor-target='status']", text: "Saved at", wait: 5
    report = TripReport.find_by!(trip: @trip)
    assert_equal [ second_id.to_i, first_id.to_i ], report.draft["photos"].map { |photo| photo["id"] }
    assert_equal "Granite slabs", report.draft["photos"].first["caption"]
    click_button "Publish report", exact: true
    assert_current_path trip_reports_path
    assert_link @trip.name, href: trip_report_path(report)
    visit edit_admin_trip_report_path(report)

    report.reload.save_draft!({ body: "Another editor's saved work" }, version: report.lock_version, actor: users(:alex))
    fill_in "Story (optional)", with: "Keep my unsaved text"
    click_button "Save draft", exact: true
    assert_selector "[role='alert']", text: "Someone else changed this report"
    assert_field "Story (optional)", with: "Keep my unsaved text"
    assert_equal "Another editor's saved work", report.reload.draft["body"]
  end

  test "refresh cover saves the draft and shows the album cover in the preview" do
    refreshed = stub_album_cover_refresh do |album_url|
      AlbumCover.create!(album_url: album_url, source_url: "https://lh3.googleusercontent.com/pw/sample=w960-h960").tap do |cover|
        cover.image.attach(io: Rails.root.join("app/assets/images/trip-reports/2026-08-14-tuolumne.jpg").open, filename: "album-cover.jpg", content_type: "image/jpeg")
      end
    end
    fill_in "Story (optional)", with: "Crew shot is in the album."
    click_button "Refresh cover", exact: true
    assert_selector "[data-report-editor-target='status']", text: "On belay! Cover updated from the album.", wait: 5
    within ".report-preview" do
      assert_link "View Photos", href: "https://photos.app.goo.gl/sample"
      assert_field "Top to bottom"
    end
    cover = find(".report-preview [data-index-crop-cover][src*='/rails/active_storage/blobs/']")
    assert_selector ".report-editor .report-crop-preview img", count: 1
    scroll_to(cover, align: :center)
    assert_predicate cover.evaluate_async_script("const done = arguments[0]; this.decode().then(() => done(this.naturalWidth), () => done(0))"), :positive?
    assert_equal [ "https://photos.app.goo.gl/sample" ], refreshed
    assert_equal "Crew shot is in the album.", TripReport.find_by!(trip: @trip).draft["body"]

    [ 1440, 390, 344 ].each do |width|
      page.driver.browser.manage.window.resize_to(width, 900)
      assert_operator page.evaluate_script("document.documentElement.scrollWidth - innerWidth"), :<=, 0, "overflow at #{width}px"
      scroll_to(find_button("Refresh cover", exact: true), align: :center)
      save_screenshot(Rails.root.join("tmp/screenshots/report-refresh-cover-#{width}.png"))
    end
  ensure
    restore_album_cover_refresh
  end

  test "editors can reframe the cover for the index and individual report" do
    album = AlbumCover.create!(album_url: @trip.photo_album_url, source_url: "https://lh3.googleusercontent.com/pw/sample=w960-h960")
    album.image.attach(io: Rails.root.join("app/assets/images/trip-reports/2026-08-14-tuolumne.jpg").open,
      filename: "album-cover.jpg", content_type: "image/jpeg")
    visit new_admin_trip_report_path(trip_id: @trip.id)

    [ 1400, 920, 360 ].each do |width|
      page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride",
        width: width, height: 900, deviceScaleFactor: 1, mobile: width < 760)
      click_button "Preview", exact: true if width <= 900
      within ".report-preview" do
        assert_field "Top to bottom"
        assert_no_field "Left to right"
        assert_text "Use the slider to move the cover photo within the preview."
        preview = find("[data-index-crop-cover]").native.rect
        crop = find(".report-cover-crop").native.rect
        assert_in_delta 16.0 / 9, preview.width.to_f / preview.height, 0.03
        assert_in_delta crop.x, preview.x, 1
        assert_in_delta crop.width, preview.width, 1
      end
      assert_selector ".report-editor .report-crop-preview img", count: 1, visible: :all
      assert_no_selector ".report-write .report-cover-crop", visible: :all
      assert_operator page.evaluate_script("document.documentElement.scrollWidth - innerWidth"), :<=, 0
    end
    assert_no_selector ".report-write"
    find_field("Top to bottom").send_keys(:home)
    assert_equal "50% 0%", find(".report-preview [data-index-crop-cover]").native.css_value("object-position")
    assert_selector "[data-report-editor-target='status']", text: "Saved at", wait: 5
    report = TripReport.find_by!(trip: @trip)
    assert_equal [ nil, "0" ], report.draft.values_at("cover_position_x", "cover_position_y")
    assert_nil report.public_payload["cover_position_y"]

    click_button "Write", exact: true
    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
    click_button "Publish report", exact: true
    assert_current_path trip_reports_path
    assert_equal "50% 0%", find("#report-#{report.id} .club-report-gallery img").native.css_value("object-position")
    visit trip_report_path(report)
    assert_equal "50% 0%", find(".club-report-hero .club-report-gallery img").native.css_value("object-position")

    visit edit_admin_trip_report_path(report)
    assert_equal "50% 0%", find(".report-preview [data-index-crop-cover]").native.css_value("object-position")
    click_button "Reset crop"
    assert_equal "50% 50%", find(".report-preview [data-index-crop-cover]").native.css_value("object-position")
    assert_selector "[data-report-editor-target='status']", text: "Saved at", wait: 5
    assert_nil report.reload.draft["cover_position_y"]
    assert_equal "0", report.public_payload["cover_position_y"]
    click_button "Publish changes", exact: true
    assert_current_path trip_reports_path
    assert_equal "50% 50%", find("#report-#{report.id} .club-report-gallery img").native.css_value("object-position")

    source = Vips::Image.new_from_file(Rails.root.join("app/assets/images/trip-reports/2026-08-14-tuolumne.jpg").to_s)
    wide_cover = source.crop(0, 0, source.width, 400).jpegsave_buffer
    album.image.attach(io: StringIO.new(wide_cover), filename: "wide-cover.jpg", content_type: "image/jpeg")
    visit edit_admin_trip_report_path(report)
    assert_no_field "Top to bottom"
    find_field("Left to right").send_keys(:end)
    assert_equal "100% 50%", find(".report-preview [data-index-crop-cover]").native.css_value("object-position")
  ensure
    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
  end

  test "refresh cover errors keep the editor text" do
    stub_album_cover_refresh { nil }
    fill_in "Story (optional)", with: "Keep this story"
    click_button "Refresh cover", exact: true
    assert_selector "[role='alert']", text: "Whipper! Couldn’t read the album cover", wait: 5
    assert_field "Story (optional)", with: "Keep this story"
    assert_no_selector ".report-preview img[src*='/rails/active_storage/']"
  ensure
    restore_album_cover_refresh
  end

  private

  def stub_album_cover_refresh(&result)
    refreshed = []
    @original_refresh = AlbumCover.method(:refresh)
    AlbumCover.define_singleton_method(:refresh) { |album_url| refreshed << album_url; result.call(album_url) }
    refreshed
  end

  def restore_album_cover_refresh
    AlbumCover.define_singleton_method(:refresh, @original_refresh) if @original_refresh
  end
end

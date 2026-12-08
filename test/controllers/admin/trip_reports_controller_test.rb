require "test_helper"

class Admin::TripReportsControllerTest < ActionDispatch::IntegrationTest
  setup do
    @trip = trips(:yosemite)
    @trip.update!(campsite_coordinator: users(:sam), auto_trip_report: true, photo_album_url: "https://photos.app.goo.gl/sample")
    travel_to Time.utc(2026, 7, 1)
  end
  teardown { travel_back }

  test "publishing from the HTML editor redirects to the public index" do
    report = TripReport.for_trip(@trip)
    report.save!
    log_in_as users(:sam)

    patch admin_trip_report_url(report), params: {
      intent: "publish", trip_report: { lock_version: report.lock_version, body: "A day on granite." }
    }
    assert_redirected_to trip_reports_url
    assert_equal "A day on granite.", report.reload.public_payload["body"]
  end

  test "a published cover override takes precedence until cleared and republished" do
    report = TripReport.for_trip(@trip)
    report.save!
    photo_url = "https://photos.google.com/share/AF1Qcrew/photo/AF1Qselected?key=abc"
    [ [ @trip.photo_album_url, "original-cover.jpg" ], [ photo_url, "selected-cover.jpg" ] ].each do |url, filename|
      cover = AlbumCover.create!(album_url: url)
      Rails.root.join("app/assets/images/trip-reports/2026-08-14-tuolumne.jpg").open do |image|
        cover.image.attach(io: image, filename: filename, content_type: "image/jpeg")
      end
    end
    log_in_as users(:sam)
    get edit_admin_trip_report_url(report)
    assert_select "label[for='trip_report_cover_image_url']", "Manual Cover Image"

    patch admin_trip_report_url(report), params: {
      trip_report: { cover_image_url: photo_url, lock_version: report.lock_version }
    }, as: :json
    assert_response :success
    assert_includes response.parsed_body["index_cover_url"], "selected-cover.jpg"
    assert_includes response.parsed_body["preview_html"], "selected-cover.jpg"

    get trip_report_url(report)
    assert_select ".club-report-hero img[src$='/original-cover.jpg']"

    patch publish_api_v1_trip_report_url(report), params: { lock_version: report.reload.lock_version }, as: :json
    assert_response :success
    get trip_reports_url
    assert_select "#report-#{report.id} img[src$='/selected-cover.jpg']"
    get trip_report_url(report)
    assert_select ".club-report-hero img[src$='/selected-cover.jpg']"
    assert_select "a[href=?]", @trip.photo_album_url, text: "View Photos"

    patch admin_trip_report_url(report), params: {
      intent: "publish", trip_report: { cover_image_url: "", lock_version: report.reload.lock_version }
    }
    assert_redirected_to trip_reports_url
    get trip_report_url(report)
    assert_select ".club-report-hero img[src$='/original-cover.jpg']"
  end

  test "cancel returns to a local origin and preserves report filters" do
    report = TripReport.for_trip(@trip)
    report.save!
    log_in_as users(:sam)
    origin = admin_trip_reports_path(status: "published")

    get edit_admin_trip_report_url(report, return_to: origin)
    assert_select "a[href='#{origin}']", text: "Cancel"

    get edit_admin_trip_report_url(report), headers: { "HTTP_REFERER" => trip_reports_url }
    assert_select "a[href='#{trip_reports_path}']", "Cancel"

    get edit_admin_trip_report_url(report, return_to: "https://example.org/reports")
    assert_select "a[href='#{admin_trip_reports_path}']", "Cancel"

    get new_admin_trip_report_url(trip_id: @trip.id, return_to: trip_reports_path)
    assert_redirected_to edit_admin_trip_report_url(report, return_to: trip_reports_path)
  end

  test "report trip selectors distinguish repeat destinations by date" do
    log_in_as users(:alex)
    other = trips(:jtree)
    other.update!(name: @trip.name, end_date: other.start_date)

    [ new_admin_trip_report_url, new_admin_trip_report_url(standalone: 1) ].each do |url|
      get url
      assert_response :success
      assert_select "select[name='trip_report[trip_id]'] option[value='#{@trip.id}'], select[name='trip_id'] option[value='#{@trip.id}']",
        text: "Yosemite Valley Spring (June 12, 2026 to June 15, 2026)"
      assert_select "select[name='trip_report[trip_id]'] option[value='#{other.id}'], select[name='trip_id'] option[value='#{other.id}']",
        text: "Yosemite Valley Spring (December 04, 2026)"
    end
  end

  test "coordinator can discover editor create and edit own trip report" do
    log_in_as users(:sam)
    get admin_trip_reports_url
    assert_response :success
    get new_admin_trip_report_url
    assert_response :success
    get new_admin_trip_report_url(trip_id: @trip.id)
    assert_response :success
    assert_select ".report-write a[href='#{admin_trip_path(@trip)}']", @trip.name
    assert_select ".report-write .report-meta", "June 12, 2026"
    assert_select ".report-preview .report-meta", "June 12, 2026"
    assert_select ".report-write .trip-type-badge", "Camping Trip"
    %w[title start_date end_date trip_type].each do |field|
      assert_select ".report-write [name='trip_report[#{field}]']", count: 0
    end
    assert_select "input[name='trip_report[location]']", count: 0
    assert_select "a[href='#{admin_trip_reports_path}']", minimum: 1
    post api_v1_trip_reports_url, params: { trip_report: { trip_id: @trip.id, body: "A private draft" } }, as: :json
    assert_response :created
    report = TripReport.last
    assert_equal "A private draft", report.draft["body"]
    get edit_admin_trip_report_url(report)
    assert_response :success
    assert_select "input[name='trip_report[location]']", count: 0
    patch api_v1_trip_report_url(report), params: { trip_report: { body: "Updated draft", lock_version: report.lock_version } }, as: :json
    assert_response :success
    assert_equal "Updated draft", report.reload.draft["body"]
    assert_equal @trip.location, report.draft["location"]
    assert_no_difference "TripReport.count" do
      post api_v1_trip_reports_url, params: { trip_report: { trip_id: @trip.id } }, as: :json
    end
    assert_response :conflict
  end

  test "coordinator cannot edit others standalone legacy or relink reports" do
    other = TripReport.for_trip(trips(:jtree))
    other.save!
    own = TripReport.for_trip(@trip)
    own.save!
    log_in_as users(:sam)
    get api_v1_trip_report_url(other), as: :json
    assert_response :forbidden
    patch api_v1_trip_report_url(other), params: { trip_report: { body: "Intrusion", lock_version: 0 } }, as: :json
    assert_response :forbidden
    post api_v1_trip_reports_url, params: { trip_report: { title: "Standalone" } }, as: :json
    assert_response :forbidden
    patch api_v1_trip_report_url(own), params: { trip_report: { trip_id: trips(:jtree).id, lock_version: 0 } }, as: :json
    assert_response :forbidden
    get api_v1_trip_reports_url, as: :json
    assert_response :success
    refute_includes response.parsed_body["reports"].map { |item| item["id"] }, other.id
  end

  test "public album stays public without exposing draft then hide stays hidden" do
    report = TripReport.for_trip(@trip)
    report.save_draft!({ body: "SECRET DRAFT" }, version: 0, actor: users(:sam))
    get trip_report_url(report)
    assert_response :success
    refute_includes response.body, "SECRET DRAFT"
    log_in_as users(:sam)
    patch publish_api_v1_trip_report_url(report), params: { lock_version: report.lock_version }, as: :json
    assert_response :success
    delete session_url
    get trip_report_url(report)
    assert_includes response.body, "SECRET DRAFT"
    log_in_as users(:sam)
    patch hide_api_v1_trip_report_url(report), params: { lock_version: report.reload.lock_version }, as: :json
    assert_response :success
    get admin_trip_reports_url
    assert_select ".report-management-row .status.danger-status", text: "Hidden"
    delete session_url
    get trip_report_url(report)
    assert_response :not_found
    get trip_reports_url
    refute_includes response.body, "SECRET DRAFT"
  end

  test "stale API returns conflict and unknown fields cannot publish" do
    report = TripReport.for_trip(@trip)
    report.save!
    log_in_as users(:sam)
    patch api_v1_trip_report_url(report), params: { trip_report: { body: "First", lock_version: 0 } }, as: :json
    assert_response :success
    patch api_v1_trip_report_url(report), params: { trip_report: { body: "Stale", lock_version: 0 } }, as: :json
    assert_response :conflict
    assert_equal "First", report.reload.draft["body"]
    patch api_v1_trip_report_url(report), params: { trip_report: { published: { body: "Bypass" }, lock_version: report.lock_version } }, as: :json
    assert_response :unprocessable_entity
    assert_empty report.reload.published
  end

  test "uploaded draft photos require permission and public photos follow published snapshot" do
    report = TripReport.for_trip(@trip)
    report.save!
    log_in_as users(:sam)
    upload = Rack::Test::UploadedFile.new(Rails.root.join("app/assets/images/trip-reports/2026-08-14-tuolumne.jpg"), "image/jpeg")
    post photos_admin_trip_report_url(report), params: { lock_version: report.lock_version, photos: [ upload ] }, headers: { "Accept" => "application/json" }
    assert_response :unprocessable_entity
    assert_empty report.reload.photos
    # Older attached photos remain private until published and remain editable.
    report.add_photos!([ upload ], version: report.lock_version, actor: users(:sam))
    photo = report.draft["photos"].first
    assert photo
    get photo_admin_trip_report_url(report, photo_id: photo["id"])
    assert_response :success
    assert_match "no-store", response.headers["Cache-Control"]
    delete session_url
    get photo_trip_report_url(report, photo_id: photo["id"])
    assert_response :not_found
    get photo_admin_trip_report_url(report, photo_id: photo["id"])
    assert_redirected_to new_session_path
    report.publish!(version: report.lock_version, actor: users(:sam))
    get photo_trip_report_url(report, photo_id: photo["id"])
    assert_response :success
    report.save_draft!({ photos: [] }, version: report.lock_version, actor: users(:sam))
    get photo_trip_report_url(report, photo_id: photo["id"])
    assert_response :success
    report.publish!(version: report.lock_version, actor: users(:sam))
    get photo_trip_report_url(report, photo_id: photo["id"])
    assert_response :not_found
  end

  test "refresh cover pulls the album cover into the editor preview" do
    report = TripReport.for_trip(@trip)
    report.save!
    other = TripReport.for_trip(trips(:jtree))
    other.save!
    refreshed = []
    result = nil
    original = AlbumCover.method(:refresh)
    AlbumCover.define_singleton_method(:refresh) do |album_url|
      refreshed << album_url
      result&.call(album_url)
    end

    post refresh_cover_admin_trip_report_url(report), as: :json
    assert_response :unauthorized
    log_in_as users(:sam)
    post refresh_cover_admin_trip_report_url(other), as: :json
    assert_response :forbidden
    assert_empty refreshed

    post refresh_cover_admin_trip_report_url(report), as: :json
    assert_response :unprocessable_entity
    assert_match "Whipper! Couldn’t read the album cover", response.parsed_body["error"]

    result = lambda do |album_url|
      AlbumCover.create!(album_url: album_url, source_url: "https://lh3.googleusercontent.com/pw/sample=w960-h960").tap do |cover|
        cover.image.attach(io: Rails.root.join("app/assets/images/trip-reports/2026-08-14-tuolumne.jpg").open, filename: "album-cover.jpg", content_type: "image/jpeg")
      end
    end
    version = report.reload.lock_version
    post refresh_cover_admin_trip_report_url(report), as: :json
    assert_response :success
    assert_equal [ "https://photos.app.goo.gl/sample" ] * 2, refreshed
    preview = Nokogiri::HTML.fragment(response.parsed_body["preview_html"])
    assert_equal "View Photos", preview.at_css('a[href="https://photos.app.goo.gl/sample"]').text
    assert preview.at_css('.club-report-gallery > img[src*="/rails/active_storage/blobs/"]')
    assert_equal version, report.reload.lock_version

    report.save_draft!({ album_url: "" }, version: report.lock_version, actor: users(:sam))
    post refresh_cover_admin_trip_report_url(report), as: :json
    assert_response :unprocessable_entity
    assert_equal "Add a Google Photos album link first", response.parsed_body["error"]
    assert_equal 2, refreshed.size
  ensure
    AlbumCover.define_singleton_method(:refresh, original) if original
  end

  test "admin can edit a legacy report and link it to a trip" do
    LegacyTripReportImport.call
    report = TripReport.find_by!(legacy_key: "2026-08-14-tuolumne")
    log_in_as users(:alex)
    get edit_admin_trip_report_url(report)
    assert_select "input[name='trip_report[title]']"
    patch api_v1_trip_report_url(report), params: { trip_report: { title: "Corrected title", lock_version: report.lock_version } }, as: :json
    assert_response :success
    assert_equal "Corrected title", report.reload.draft["title"]

    patch api_v1_trip_report_url(report), params: {
      trip_report: { trip_id: @trip.id, title: "Old form title", start_date: "2026-08-14",
                     end_date: "2026-08-14", trip_type: "day_trip", lock_version: report.lock_version }
    }, as: :json
    assert_response :success
    assert_equal @trip.id, report.reload.trip_id
    assert_equal @trip.name, report.draft["title"]
    assert_equal @trip.start_date.to_s, report.draft["start_date"]
    assert_equal @trip.end_date.to_s, report.draft["end_date"]
    assert_equal @trip.trip_type, report.draft["trip_type"]
    assert_equal @trip.name, report.public_payload["title"]
    assert_includes response.parsed_body["linked_trip_html"], @trip.name
    assert report.draft["legacy_image"].present?

    get trip_report_url(report)
    assert_select "h1", @trip.name
    assert_select "h1 + .club-report-metadata .trip-type-badge", "Camping Trip"
  end

  test "non coordinators and finance-only admins cannot manage reports" do
    @trip.update!(campsite_coordinator: users(:alex))
    assign_role(users(:sam), :finance_admin)
    log_in_as users(:sam)
    get api_v1_trip_reports_url, as: :json
    assert_response :forbidden
    get new_admin_trip_report_url(trip_id: @trip.id), as: :json
    assert_response :forbidden
  end

  test "report writes require the signed in browser CSRF token" do
    log_in_as users(:sam)
    old_setting = ActionController::Base.allow_forgery_protection
    ActionController::Base.allow_forgery_protection = true
    get admin_trip_reports_url
    csrf = css_select('meta[name="csrf-token"]').first["content"]
    post api_v1_trip_reports_url, params: { trip_report: { trip_id: @trip.id } }, as: :json
    assert_response :unprocessable_entity
    post api_v1_trip_reports_url, params: { trip_report: { trip_id: @trip.id } }, headers: { "X-CSRF-Token" => csrf }, as: :json
    assert_response :created
  ensure
    ActionController::Base.allow_forgery_protection = old_setting
  end

  test "malformed data and non images cannot change a report" do
    report = TripReport.for_trip(@trip)
    report.save!
    log_in_as users(:sam)
    post api_v1_trip_reports_url, params: { trip_report: { trip_id: [ @trip.id ] } }, as: :json
    assert_response :unprocessable_entity
    get api_v1_trip_reports_url, params: { q: [ "invalid" ] }, as: :json
    assert_response :unprocessable_entity
    [ { photos: "wrong" }, { title: 123 }, { photos: [ { id: 1, extra: true } ] },
      { cover_position_y: "101" }, { cover_position_x: "left" } ].each do |invalid|
      patch api_v1_trip_report_url(report), params: { trip_report: invalid.merge(lock_version: report.lock_version) }, as: :json
      assert_response :unprocessable_entity
    end
    upload = Rack::Test::UploadedFile.new(Rails.root.join("README.md"), "image/jpeg")
    post photos_api_v1_trip_report_url(report), params: { lock_version: report.lock_version, photos: [ upload ] }, headers: { "Accept" => "application/json" }
    assert_response :unprocessable_entity
    assert_empty report.reload.photos
    assert_equal @trip.name, report.draft["title"]
  end
end

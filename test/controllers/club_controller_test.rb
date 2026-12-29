require "test_helper"

class ClubControllerTest < ActionDispatch::IntegrationTest
  setup { LegacyTripReportImport.call }
  test "club pages are public and linked from navigation" do
    get about_url
    assert_response :success
    assert_select "h1", "About the Club"
    assert_select "nav.public-nav details[open]", count: 0
    assert_select "nav.public-nav > details", count: 4
    assert_select "nav.public-nav > details:first-of-type summary", "Trips"
    assert_select "nav.public-nav > details:first-of-type a[href='#{trips_path}']", "Upcoming trips"
    assert_select "nav.public-nav > details:first-of-type a[href='#{past_trips_path}']", "Past Trips"
    assert_select "nav.public-nav > details:first-of-type a[href='#{trip_reports_path}']", "Trip Reports"
    assert_select "nav.public-nav > details:nth-of-type(2) a:first-child[href='#{join_the_list_path}']", "Join the email group"
    assert_select "nav.public-nav > details:nth-of-type(3) > summary", "Club"
    assert_select "nav.public-nav > details:nth-of-type(3) > .public-nav-dropdown > a[href='#{membership_path}']", "Membership"
    assert_select "nav.public-nav > details:nth-of-type(3) > .public-nav-dropdown > a[href='#{history_path}']", "History"
    assert_select "nav.public-nav > details:nth-of-type(4) a[href='#{new_help_request_path}']", "Get Help"
    assert_select "nav.public-nav > details:nth-of-type(3) > .public-nav-dropdown > a[href='#{about_path}']", "About"
    assert_select "nav.public-nav > details:nth-of-type(3) > .public-nav-dropdown > a" do |links|
      assert_equal [ "Membership", "History", "About" ], links.map(&:text)
    end
    assert_select "nav.public-nav > details:nth-of-type(4) summary", "Help"
    assert_select "nav.public-nav > details:nth-of-type(4) a[href=?]", how_tos_path, text: "How-To Articles"
    assert_select "nav.public-nav a.nav-auth-login[href='#{new_session_path}']", "Log in"
    assert_select "nav.public-nav a.nav-auth-signup[href='#{new_registration_path}']", "Signup"
    assert_select "nav.club-subnav", count: 0

    get membership_url
    assert_response :success
    assert_select "h1", "Membership"
    assert_select ".club-requirements li", count: 4
    assert_select "nav.club-subnav", count: 0

    get history_url
    assert_response :success
    assert_select "h1", "History"
    assert_select ".club-copy p", "by Steve Roper (reprinted with permission)"
    assert_select ".club-copy p", /They are the first modern-day climbing heroes of Yosemite/
    assert_select ".club-history-photos img", count: 4
    assert_select ".club-timeline", count: 0
  end

  test "past trips has a public top-level page" do
    get past_trips_url
    assert_response :success
    assert_select "h1", "Past Trips"
    log_in_as_member
    get past_trips_url
    assert_response :success
    assert_select "h1", "Past Trips"
    assert_select ".club-report", count: 0
    assert_select "nav.public-nav a[href='#{trip_reports_path}']", count: 1
  end

  test "the public report archive links to individual stories and albums" do
    get trip_reports_url
    assert_response :success
    assert_select "h1", "Trip Reports"
    assert_select ".club-report", count: 22
    assert_select ".club-report-grid .club-report-gallery img[loading='lazy'][width][height]", count: 21
    assert_select ".club-report-feature .club-report-gallery img[loading='eager'][width][height]", count: 1
    assert_select ".club-report-gallery img[src^='/assets/trip-reports/']", count: 22
    assert_select ".club-report-gallery-placeholder", count: 0
    thumbnails = Rails.root.glob("app/assets/images/trip-reports/*.jpg")
    assert_equal 22, thumbnails.size
    thumbnails.each do |file|
      assert_equal "\xFF\xD8".b, File.binread(file, 2), "#{file.basename} must be a JPEG, not an error response"
      path = ActionController::Base.helpers.asset_path("trip-reports/#{file.basename}")
      assert_select ".club-report-gallery img[src='#{path}']", count: 1
    end
    featured = TripReport.find_by!(legacy_key: "2026-08-22-snowshed-tahoe")
    featured_title = "Trad Beyond the Basics class, extra climbing day and an unexpected rave - Snowshed Tahoe"
    assert_select ".club-report-feature#report-#{featured.id} h2 + .club-report-metadata .report-meta", "August 22, 2026"
    assert_select ".club-report-feature#report-#{featured.id} h2", featured_title
    assert_select ".club-report-feature .club-report-excerpt", /A crew of cragmont clubbers/
    assert_select ".club-report-grid #report-#{featured.id}", count: 0
    assert_select ".club-report-grid .club-report-content a", "Yosemite Valley"
    TripReport.public_reports.each do |report|
      path = report.persisted? ? trip_report_path(report) : trip_trip_report_path(report.trip)
      assert_select ".club-report-content a[href='#{path}']", count: 1
      assert_select "#report-#{report.id} .club-report-metadata .report-meta", Date.iso8601(report.public_payload["start_date"]).to_fs(:long)
      assert_select ".club-report a.report-read-link[href='#{path}']", text: "Read report",
        count: report.public_payload["body"].present? ? 1 : 0
    end
    assert_select ".club-report-gallery a, .club-report details, .club-report-copy, .club-report .trip-type-badge", count: 0
    assert_select ".club-report-actions a[href='https://photos.app.goo.gl/eomxL1uoWFnRjkkJ6']", "View Photos"
    assert_select ".club-report a", text: "Edit report", count: 0

    report = TripReport.find_by!(legacy_key: "2026-08-22-snowshed-tahoe")
    get trip_report_url(report)
    assert_response :success
    assert_select "h1", featured_title
    assert_select "h1 + .club-report-metadata .report-meta", "August 22, 2026"
    assert_select ".club-report-copy p", /Vertical Pursuits/
    assert_select ".club-report details", count: 0
    assert_select ".club-report a.button.secondary[href='#{report.public_payload["album_url"]}']", "View Photos"
    assert_select ".club-report a", text: "Edit report", count: 0
    assert_select "main a[href='#{trip_reports_path}']", "Back"
  end

  test "a saved album cover replaces the archive thumbnail on the card and full report" do
    album = "https://photos.app.goo.gl/eomxL1uoWFnRjkkJ6"
    cover = AlbumCover.create!(album_url: album, source_url: "https://lh3.googleusercontent.com/pw/crew=w960-h960")
    cover.image.attach(io: Rails.root.join("app/assets/images/trip-reports/2026-08-14-tuolumne.jpg").open, filename: "album-cover.jpg", content_type: "image/jpeg")

    get trip_reports_url
    assert_response :success
    assert_select ".club-report-gallery img[src^='/assets/trip-reports/']", count: 21
    assert_select ".club-report-gallery > img[src*='/rails/active_storage/blobs/']", count: 1
    assert_select ".club-report-actions a[href='#{album}']", text: "View Photos", count: 1
    get css_select(".club-report-gallery img[src*='/rails/active_storage/']").first["src"]
    follow_redirect!
    assert_response :success
    assert_equal "image/jpeg", response.media_type

    get trip_report_url(TripReport.find_by!(legacy_key: "2026-09-18-yosemite-valley"))
    assert_select ".club-report-gallery img", count: 1
    assert_select ".club-report-gallery > img[src*='/rails/active_storage/blobs/']", count: 1
    assert_select ".club-report a[href='#{album}']", text: "View Photos", count: 1
  end

  test "an automatic report shows its album cover once one is saved" do
    trip = trips(:yosemite)
    trip.update!(start_date: Date.new(2026, 6, 12), end_date: Date.new(2026, 6, 15), auto_trip_report: true,
      photo_album_url: "https://photos.app.goo.gl/automatic")
    expected_date = "June 12, 2026"
    travel_to Time.utc(2026, 10, 6) do
      get trip_reports_url
      assert_select ".club-report-content a[href='#{trip_trip_report_path(trip)}']", trip.name
      assert_select "#report-trip-#{trip.id} h3 + .club-report-metadata > .report-meta", text: expected_date
      assert_select "#report-trip-#{trip.id} .report-meta + .trip-type-badge", count: 1
      assert_select ".club-report a.report-read-link[href='#{trip_trip_report_path(trip)}']", count: 0
      assert_select ".club-report-actions a[href='#{trip.photo_album_url}']", "View Photos"

      get trip_trip_report_url(trip)
      assert_select ".club-report .report-meta", text: expected_date
      assert_select ".club-report .report-meta + .trip-type-badge", count: 1
      assert_select ".club-report-hero h1", trip.name
      assert_select ".club-report-gallery-placeholder", count: 1
      assert_select ".club-report a.button.secondary[href='#{trip.photo_album_url}']", "View Photos"

      cover = AlbumCover.create!(album_url: trip.photo_album_url, source_url: "https://lh3.googleusercontent.com/pw/auto=w960-h960")
      cover.image.attach(io: Rails.root.join("app/assets/images/trip-reports/2026-08-14-tuolumne.jpg").open, filename: "album-cover.jpg", content_type: "image/jpeg")
      get trip_trip_report_url(trip)
      assert_select ".club-report-gallery-placeholder", count: 0
      assert_select ".club-report-gallery > img[src*='/rails/active_storage/blobs/']", count: 1
      assert_select ".club-report a[href='#{trip.photo_album_url}']", text: "View Photos", count: 1
    end
  end

  test "page switching stays in the top navigation rather than page content" do
    log_in_as_member
    resource_paths = Resource::CATEGORIES.keys.map { |category| resource_category_path(category) }
    destinations = [ trips_path, past_trips_path, past_trips_trips_path, trip_reports_path,
      about_path, membership_path, history_path, join_the_list_path, join_whatsapp_path ] + resource_paths
    article = Resource.create!(user: users(:sam), category: "news", kind: "article", title: "Club news", body: "Fresh chalk.")
    report_path = trip_report_path(TripReport.first!)
    (destinations.uniq + [ report_path, resource_article_path("news", article) ]).each do |path|
      get path
      assert_response :success
      assert_select "nav.public-nav a[href='#{trips_path}']", count: 1
      assert_select "nav.public-nav a[href='#{membership_path}']", count: 1
      destinations.each do |destination|
        next if path == membership_path && destination == join_the_list_path
        if path == report_path && destination == trip_reports_path
          assert_select "main a[href='#{destination}']", text: "Back", count: 1
        else
          assert_select "main a[href='#{destination}']", count: 0
        end
      end
      assert_select "main nav.club-subnav", count: 0
    end
  end

  test "the Community page keeps both WhatsApp invite formats behind login" do
    url = "https://chat.whatsapp.com/example?mode=gi_t"
    settings = SiteSetting.current
    gym_url = "https://chat.whatsapp.com/exampleGym?mode=gi_t"
    settings.update!(whatsapp_subgroup_invites: { gym_climbing: gym_url, outdoor_trips: "https://chat.whatsapp.com.invalid/test" })
    File.open(file_fixture("how_tos/site.png")) do |io|
      settings.whatsapp_qr.attach(io: io, filename: "club.png", content_type: "image/png", metadata: { custom: { invite_url: url } })
    end
    get join_whatsapp_path
    assert_response :success
    assert_select "nav.public-nav > details:nth-of-type(2) a[href=?]", join_whatsapp_path, text: "Join WhatsApp"
    assert_select "h1.page-title-with-icon svg[aria-hidden=true]"
    assert_select "h1 span", "Join WhatsApp"
    assert_select "title", "Join WhatsApp | Cragmont Climbing Club"
    assert_select "main .club-lead", "Join our WhatsApp community to find a climbing partner or plan a gym session."
    assert_select "main h2", "Subgroups"
    approval_note = "Due to past spam attacks, a group admin must approve your request to join."
    assert_select "main .club-copy p", approval_note
    assert_equal [ "Gym climbing", "Outdoor trips", "Aid climbing", "Bouldering" ],
      css_select("main .club-copy li").map { |item| item.text.strip }
    assert_select "main a[href=?]", new_session_path(return_to: join_whatsapp_path)
    assert_select "main img", count: 0
    assert_not_includes response.body, "chat.whatsapp.com"
    get whatsapp_qr_path
    assert_response :not_found

    log_in_as users(:sam)
    get join_whatsapp_path
    assert_select "main .club-copy p", approval_note
    assert_select "main a[href=?][rel='noopener noreferrer']", url, text: "Join CCC General Community"
    assert_select "main li a", count: 1
    assert_select "main li a[href=?][rel='noopener noreferrer']", gym_url, text: "Gym climbing"
    assert_select "main img[src=?]", whatsapp_qr_path
    assert_includes response.headers["Cache-Control"], "no-store"
    get whatsapp_qr_path
    assert_response :success
    assert_equal "image/png", response.media_type
    assert_equal file_fixture("how_tos/site.png").binread, response.body.b
    assert_includes response.headers["Cache-Control"], "no-store"
  end

  test "a missing or untrusted invite provides a Help link without a QR code" do
    log_in_as users(:alex)
    get join_whatsapp_path
    assert_select "main a[href=?]", new_help_request_path
    File.open(file_fixture("how_tos/site.png")) do |io|
      SiteSetting.current.whatsapp_qr.attach(io: io, filename: "club.png", content_type: "image/png",
        metadata: { custom: { invite_url: "https://chat.whatsapp.com.invalid/example" } })
    end
    get join_whatsapp_path
    assert_select "main img", count: 0
    assert_not_includes response.body, "chat.whatsapp.com"
    get whatsapp_qr_path
    assert_response :not_found
  end

  test "public pages do not show the obsolete site beta banner" do
    [ root_url, trips_url, trip_reports_url, about_url, membership_url, history_url, join_the_list_url,
      new_session_url, new_registration_url, new_help_request_url ].each do |url|
      get url
      assert_response :success
      assert_no_match(/still getting dialed in/i, response.body, url)
    end
    log_in_as_member
    [ past_trips_url, trip_url(trips(:yosemite)) ].each do |url|
      get url
      assert_response :success
      assert_no_match(/still getting dialed in/i, response.body, url)
    end
  end

  test "join page embeds the existing Google Form with an accessible fallback" do
    get join_the_list_url
    assert_select "h1 span", "Join the email group"
    assert_select "title", "Join the email group | Cragmont Climbing Club"
    assert_select ".club-copy > p", count: 2
    assert_select ".club-copy .club-lead", /Stay in the loop/
    assert_select "h1.page-title-with-icon svg[aria-hidden=true]"
    assert_response :success
    form_url = "https://docs.google.com/forms/d/e/1FAIpQLSdGYS2L_RzoxMxIVP9vM51bdzqy9ivHLbizCE6aS_6FigywXQ/viewform"
    assert_select "iframe.club-form[src='#{form_url}?embedded=true'][title='Join the Cragmont Climbing Club email list']"
    assert_select "a[href='#{form_url}'][target='_blank']", "Open the form in a new tab"
    assert_select "nav.club-subnav", count: 0
  end
end

require "application_system_test_case"

class ReimbursementTripCreationTest < ApplicationSystemTestCase
  WEATHER_PLACEHOLDER = "https://climbingweather.com/area/518/detail/USA/California/Yosemite-National-Park"

  setup do
    users(:alex).roles = [ roles(:platform_admin) ]
    @submission = users(:sam).reimbursement_requests.create!(campground: campgrounds(:hidden_valley),
      arrival_date: "2027-11-05", checkout_date: "2027-11-08", campsite_number: "007B",
      registration_number: "REG-35", fees_paid: "73.25",
      field_confirmations: ReimbursementRequest::REVIEW_FIELDS.index_with { users(:alex).id })
    log_in_as(users(:alex))
  end

  teardown do
    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
  end

  test "both direct and existing trip forms start with editable capacities on desktop and phone" do
    trip = trips(:yosemite)
    @submission.update!(arrival_date: trip.start_date, checkout_date: trip.end_date)
    [ new_admin_trip_campsite_path(trip), new_admin_reimbursement_request_campsite_path(@submission) ].each do |path|
      [ 1366, 760, 360, 320 ].each do |width|
        set_width(width)
        visit path
        assert_field "Participant capacity", with: "6"
        assert_field "Car capacity", with: "2"
        fill_in "Participant capacity", with: "7"
        fill_in "Car capacity", with: "0"
        assert_field "Participant capacity", with: "7"
        assert_field "Car capacity", with: "0"
        assert page.evaluate_script("document.documentElement.scrollWidth <= innerWidth")
      end
    end
  end

  test "a matching trip and new trip are both available without writing on cancel" do
    trip = trips(:yosemite)
    @submission.update!(arrival_date: trip.start_date, checkout_date: trip.end_date)
    assert_no_difference [ "Trip.count", "Campsite.count" ] do
      [ 1366, 760, 320 ].each do |width|
        set_width(width)
        visit new_admin_reimbursement_request_campsite_path(@submission)
        assert_selector "select#campsite_trip_id option[value='#{trip.id}']", visible: :all
        assert page.evaluate_script("document.documentElement.scrollWidth <= innerWidth")
        click_link "Create trip and add campsite"
        assert_field "Trip name", with: @submission.campground.name
        assert_field "Location", with: @submission.campground.location
        assert_field "Start date", with: trip.start_date.iso8601
        assert_field "End date", with: trip.end_date.iso8601
        assert_field "Participant capacity", with: "6"
        assert_field "Car capacity", with: "2"
        assert_selector ".trip-reservation", text: "007B"
        click_link "Cancel"
        assert_current_path admin_campsite_reviews_path
      end
    end
  end

  test "direct camping trip creation keeps its required trip name after validation" do
    visit new_admin_trip_path(trip_type: "camping")
    [ 1366, 360 ].each do |width|
      set_width(width)
      assert_field "Trip name", placeholder: "Upper Pines", with: ""
      assert_field "Location", placeholder: "Yosemite Valley", with: ""
      assert_field "Google Photo Album", placeholder: "https://photos.app.goo.gl/BsK1pLGLWDWkJkWK7", with: ""
      assert_field "WhatsApp group", placeholder: "https://chat.whatsapp.com/ExampleGroupInvite", with: ""
      assert_field "Weather", placeholder: WEATHER_PLACEHOLDER, with: ""
      assert_selector "label[for=trip_name] .required-marker"
      assert page.evaluate_script("document.documentElement.scrollWidth <= innerWidth")
    end
    fill_in "Trip name", with: "Spring weekend"
    page.execute_script("const form = document.querySelector('#admin-trip-form'); form.noValidate = true; form.requestSubmit()")
    assert_selector ".form-errors"
    assert_field "Trip name", with: "Spring weekend"
  end

  test "open and cancel a new trip from a confirmed request without writing any records" do
    assert_no_difference [ "Trip.count", "Campsite.count" ] do
      visit admin_campsite_reviews_path(status: "all")
      click_link "Add to trip"
      find_link("Create trip and add campsite").send_keys(:enter)
      assert_selector "#admin-trip-form .trip-reservation legend", text: "Campsite to be added"
      assert_selector ".trip-reservation + fieldset legend", text: "Trip Basics"
      assert_no_selector "legend", text: "Campsite setup"
      assert_field "Trip name", placeholder: "Upper Pines", with: "Hidden Valley"
      assert_field "Location", placeholder: "Yosemite Valley", with: "Joshua Tree National Park"
      assert_field "Google Photo Album", placeholder: "https://photos.app.goo.gl/BsK1pLGLWDWkJkWK7", with: ""
      assert_field "WhatsApp group", placeholder: "https://chat.whatsapp.com/ExampleGroupInvite", with: ""
      assert_field "Weather", placeholder: WEATHER_PLACEHOLDER, with: ""
      assert_field "Start date", with: "2027-11-05"
      assert_field "End date", with: "2027-11-08"
      [ 1366, 760, 360, 320 ].each do |width|
        set_width(width)
        assert page.evaluate_script("document.documentElement.scrollWidth <= innerWidth"), "Trip form overflow at #{width}px"
        assert find(".trip-reservation .receipt-review-details").evaluate_script("this.scrollWidth <= this.clientWidth && this.scrollHeight <= this.clientHeight")
        assert find_button("Create trip and add campsite").evaluate_script("this.scrollWidth <= this.clientWidth")
        notes = find_field("Notes").native.rect
        assert_operator notes.y + notes.height, :<, find(".trip-reservation + fieldset legend").native.rect.y
      end
      fill_in "Trip name", with: "Not saved"
      click_link "Cancel"
      assert_current_path admin_campsite_reviews_path(status: "all", page: 1)
      assert_link "Add to trip"
      assert_nil @submission.reload.campsite
    end
  end

  test "a phone retry preserves the reservation and saves the displayed campsite with a longer trip" do
    set_width(360)
    visit new_admin_reimbursement_request_campsite_path(@submission)
    click_link "Create trip and add campsite"
    assert_selector ".trip-reservation", text: "Hidden Valley"
    assert_selector ".trip-reservation", text: "007B"
    fill_in "Trip name", with: "Desert weekend"
    fill_in "Location", with: "Joshua Tree"
    fill_in "Google Photo Album", with: "https://photos.app.goo.gl/FictionalTestAlbum"
    fill_in "WhatsApp group", with: "https://example.test/fictional-group"
    fill_in "Weather", with: "https://example.test/desert-forecast"
    assert_field "Participant capacity", with: "6"
    assert_field "Car capacity", with: "2"
    fill_in "Participant capacity", with: "8"
    fill_in "Car capacity", with: "3"
    page.execute_script("arguments[0].value = '2027-11-07'", find_field("End date"))
    click_button "Create trip and add campsite"
    assert_selector ".form-errors", text: "must be within the trip dates"
    assert_nil Trip.find_by(name: "Desert weekend")
    assert_nil @submission.reload.campsite
    assert_field "End date", with: "2027-11-07"
    assert_field "Participant capacity", with: "8"
    assert_field "Car capacity", with: "3"
    assert_field "Trip name", with: "Desert weekend"
    assert_field "Location", with: "Joshua Tree"
    assert_field "Google Photo Album", with: "https://photos.app.goo.gl/FictionalTestAlbum"
    assert_field "WhatsApp group", with: "https://example.test/fictional-group"
    assert_field "Weather", with: "https://example.test/desert-forecast"
    within ".trip-reservation" do
      assert_text "Hidden Valley"
      assert_text "007B"
      assert_text "Nov 8, 2027"
    end
    page.execute_script("arguments[0].value = '2027-11-09'", find_field("End date"))
    assert_difference [ "Trip.count", "Campsite.count" ], 1 do
      click_button "Create trip and add campsite"
      assert_selector ".admin-campsite-card", text: /Hidden Valley.*007B/m
    end
    site = @submission.reload.campsite
    assert_selector "#admin-campsite-#{site.id}"
    assert_equal "Desert weekend", site.trip.name
    assert_equal "Joshua Tree", site.trip.location
    assert_equal "https://example.test/desert-forecast", site.trip.weather_url
    assert_equal "https://example.test/fictional-group", site.trip.whatsapp_group
    assert_equal "https://photos.app.goo.gl/FictionalTestAlbum", site.trip.photo_album_url
    assert_equal "2027-11-09", site.trip.end_date.iso8601
    assert_equal @submission.checkout_date, site.checkout_date
    assert_equal @submission.campground, site.campground
    assert_equal "007B", site.site_number
    assert_equal [ 8, 3 ], [ site.participant_capacity, site.car_capacity ]
  end

  test "a missing site number is grouped with the campsite fields above the trip dates" do
    @submission.update!(campsite_number: nil, registration_number: nil)
    visit new_admin_reimbursement_request_campsite_path(@submission)
    click_link "Create trip and add campsite"
    within ".trip-reservation" do
      assert_selector "label[for=campsite_site_number] .required-marker"
      assert_field "Campsite #", with: ""
      assert_field "Participant capacity"
      assert_field "Car capacity"
      assert_field "Notes"
      assert_no_field "Start date"
    end
    [ 1366, 981, 760, 320 ].each do |width|
      set_width(width)
      assert page.evaluate_script("document.documentElement.scrollWidth <= innerWidth"), "Trip form overflow at #{width}px"
      assert_selector ".trip-reservation + fieldset #trip_start_date"
    end
  end

  private

  def set_width(width)
    page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride",
      width: width, height: 900, deviceScaleFactor: 1, mobile: width <= 760)
  end
end

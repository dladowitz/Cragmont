require "test_helper"

class Admin::CampgroundsControllerTest < ActionDispatch::IntegrationTest
  setup do
    log_in_as(users(:alex))
  end

  test "can view campgrounds index" do
    get admin_campgrounds_url

    assert_response :success
    assert_select "h1.visually-hidden"
    assert_select "h2", "Campground directory"
    assert_select "td", text: "Upper Pines"
    assert_select ".page-title-with-icon svg[aria-hidden=true]"
    assert_select "th", text: "Recreation.gov"
    assert_select "td[data-label='Recreation.gov']", text: "Yes", count: 1
    assert_select "td[data-label='Recreation.gov']", text: "No", count: 1
    assert_select "th", text: "Campsites", count: 0
  end

  test "can view campground details" do
    get admin_campground_url(campgrounds(:upper_pines))

    assert_response :success
    assert_select "h1.visually-hidden"
    assert_select ".panel-header", text: /Upper Pines/
    assert_select ".panel-header label[for=campground_recreation_gov]", text: "Recreation.gov campground"
    assert_select "label span + #campground_recreation_gov[type=checkbox][disabled][checked]"
    assert_select "td", text: "A12"
  end

  test "can create campground" do
    assert_difference "Campground.count", 1 do
      post admin_campgrounds_url, params: {
        campground: {
          name: "Camp 4",
          location: "Yosemite National Park",
          website: "https://example.com/camp-4",
          notes: "Classic climber campground."
        }
      }
    end

    campground = Campground.find_by!(name: "Camp 4")
    assert_redirected_to admin_campground_url(campground)
    assert_not campground.recreation_gov?
  end

  test "can render new campground form" do
    get new_admin_campground_url

    assert_response :success
    assert_select "label[for=campground_recreation_gov]", text: "Recreation.gov campground"
    assert_select "#campground_recreation_gov[type=checkbox]:not([checked]):not([required])"
  end

  test "admins can set the Recreation.gov flag at creation and change it in either direction" do
    post admin_campgrounds_url, params: { campground: { name: "Pine Ridge", location: "California", recreation_gov: "1" } }
    campground = Campground.find_by!(name: "Pine Ridge")
    assert_redirected_to admin_campground_url(campground)
    assert campground.recreation_gov?
    follow_redirect!
    assert_select "label span + #campground_recreation_gov[type=checkbox][disabled][checked]"

    get edit_admin_campground_url(campground)
    assert_select "#campground_recreation_gov[checked]"
    assert_select "input[type=hidden][name='campground[recreation_gov]'][value='0']"

    patch admin_campground_url(campground), params: { campground: { recreation_gov: "0" } }
    assert_redirected_to admin_campground_url(campground)
    assert_not campground.reload.recreation_gov?
    follow_redirect!
    assert_select "#campground_recreation_gov[type=checkbox][disabled]:not([checked])"
    get edit_admin_campground_url(campground)
    assert_select "#campground_recreation_gov:not([checked])"

    patch admin_campground_url(campground), params: { campground: { recreation_gov: "1" } }
    assert campground.reload.recreation_gov?
  end

  test "invalid campground forms retain the submitted checkbox without saving it" do
    post admin_campgrounds_url, params: { campground: { name: "", recreation_gov: "1" } }
    assert_response :unprocessable_entity
    assert_select "#campground_recreation_gov[checked]"

    campground = campgrounds(:hidden_valley)
    patch admin_campground_url(campground), params: { campground: { location: "", recreation_gov: "1" } }
    assert_response :unprocessable_entity
    assert_select "#campground_recreation_gov[checked]"
    assert_not campground.reload.recreation_gov?
  end

  test "finance access alone cannot manage campground flags" do
    delete session_url
    log_in_as(assign_role(users(:sam), :finance_admin))
    campground = campgrounds(:hidden_valley)
    get edit_admin_campground_url(campground)
    assert_redirected_to root_url
    assert_no_difference "Campground.count" do
      post admin_campgrounds_url, params: { campground: { name: "Pine Ridge", location: "California", recreation_gov: "1" } }
      assert_redirected_to root_url
    end
    patch admin_campground_url(campground), params: { campground: { recreation_gov: "1" } }
    assert_redirected_to root_url
    assert_not campground.reload.recreation_gov?
  end

  test "can update campground" do
    patch admin_campground_url(campgrounds(:hidden_valley)), params: {
      campground: {
        name: "Hidden Valley Campground",
        location: "Joshua Tree National Park",
        website: campgrounds(:hidden_valley).website,
        notes: campgrounds(:hidden_valley).notes
      }
    }

    assert_redirected_to admin_campground_url(campgrounds(:hidden_valley))
    assert_equal "Hidden Valley Campground", campgrounds(:hidden_valley).reload.name
  end

  test "can render edit campground form" do
    get edit_admin_campground_url(campgrounds(:upper_pines))

    assert_response :success
  end

  test "can delete unused campground" do
    campground = Campground.create!(name: "Unused", location: "Somewhere")

    assert_difference "Campground.count", -1 do
      delete admin_campground_url(campground)
    end

    assert_redirected_to admin_campgrounds_url
  end
end

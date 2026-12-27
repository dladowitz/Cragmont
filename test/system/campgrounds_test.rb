require "application_system_test_case"

class CampgroundsTest < ApplicationSystemTestCase
  test "admins can set and clear the Recreation.gov flag and see the saved value" do
    log_in_as(users(:alex))
    visit new_admin_campground_path
    label = "Recreation.gov campground"
    assert_unchecked_field label
    fill_in "Name", with: "Pine Ridge"
    fill_in "Location", with: "California"
    find_field(label).send_keys(:space)
    assert_checked_field label
    click_button "Create Campground"
    assert_checked_field label, disabled: true

    find_link("Edit campground").send_keys(:enter)
    assert_checked_field label
    uncheck label
    click_button "Update Campground"
    assert_unchecked_field label, disabled: true
    find_link("Edit campground").send_keys(:enter)
    assert_unchecked_field label
  end
end

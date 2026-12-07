require "test_helper"

class SiteSettingTest < ActiveSupport::TestCase
  test "current returns a persisted settings row with defaults" do
    setting = SiteSetting.current

    assert setting.persisted?
    assert_equal SiteSetting::DEFAULT_LIABILITY_WARNING, setting.liability_warning
    assert_equal SiteSetting::DEFAULT_DAY_TRIP_SAFETY_REMINDER, setting.day_trip_safety_reminder
  end

  test "global content is required" do
    setting = SiteSetting.current
    setting.liability_warning = ""
    setting.day_trip_safety_reminder = ""

    assert_not setting.valid?
    assert setting.errors[:liability_warning].any?
    assert setting.errors[:day_trip_safety_reminder].any?
  end
end

require "test_helper"
require "capybara/selenium/driver_specializations/chrome_driver"

# Remove once the Capybara release includes https://github.com/teamcapybara/capybara/pull/2868.
# Chrome 158 rejects the wildcard origin in Capybara 3.40's reset.
module ChromeStorageResetCompatibility
  private

  def execute_cdp(command, params = {})
    super
  rescue Selenium::WebDriver::Error::InvalidArgumentError => error
    raise unless command == "Storage.clearDataForOrigin" && params[:origin] == "*" &&
      error.message.include?("* is not a valid URL")

    storage_types = params.fetch(:storageTypes).split(",")
    super("Network.clearBrowserCookies", {}) if storage_types.delete("cookies")
    origin = Capybara.current_session.server&.base_url
    if origin && storage_types.any?
      super(command, params.merge(origin: origin, storageTypes: storage_types.join(",")))
    end
  end
end

if Gem.loaded_specs.fetch("capybara").version == Gem::Version.new("3.40.0")
  Capybara::Selenium::Driver::ChromeDriver.prepend(ChromeStorageResetCompatibility)
end

# Keep CSS motion from moving targets during native browser interactions.
Capybara.disable_animation = true

class ApplicationSystemTestCase < ActionDispatch::SystemTestCase
  driven_by :selenium, using: :headless_chrome, screen_size: [ 1400, 1000 ] do |options|
    # Fixture passwords must not open Chrome dialogs over the app under test.
    options.add_preference("credentials_enable_service", false)
    options.add_preference("profile.password_manager_enabled", false)
    options.add_preference("profile.password_manager_leak_detection", false)
  end

  def log_in_as(user)
    visit new_session_path
    fill_in "Email", with: user.email
    fill_in "Password", with: "password"
    click_button "Log in", exact: true
    assert_selector ".account-nav"
  end
end

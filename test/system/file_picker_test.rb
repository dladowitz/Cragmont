require "application_system_test_case"

class FilePickerTest < ApplicationSystemTestCase
  test "article, receipt and trip uploads use the How-To button style at every width" do
    log_in_as users(:alex)
    [ new_resource_path, new_reimbursement_path(request_type: "campsite_registration"),
      new_reimbursement_path(request_type: "club_expense"), new_admin_trip_path(trip_type: "day_trip"),
      new_admin_trip_path(trip_type: "gym_outing"), new_help_request_path ].each do |path|
      visit path
      if path == new_resource_path
        choose "Write an article"
        click_button "Image", exact: true
      end
      input = find("input[type=file]")
      [ 1440, 760, 360, 344 ].each do |width|
        page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: width, height: 900,
          deviceScaleFactor: 1, mobile: width <= 760)
        style = page.evaluate_script(<<~JS, input)
          ((input) => {
            const file = getComputedStyle(input, "::file-selector-button")
            const accent = getComputedStyle(document.documentElement).getPropertyValue("--accent").trim()
            const swatch = document.createElement("span")
            swatch.style.color = accent
            return [file.color, file.backgroundColor, file.minHeight, file.fontWeight, swatch.style.color,
              input.getBoundingClientRect().right <= innerWidth]
          })(arguments[0])
        JS
        color, background, height, weight, accent, fits = style
        assert fits, "#{path} at #{width}px"
        if path == new_help_request_path
          assert_equal accent, background
        else
          assert_equal [ accent, "44px", "600" ], [ color, height, weight ], "#{path} at #{width}px"
        end
      end
    end
  ensure
    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
  end
end

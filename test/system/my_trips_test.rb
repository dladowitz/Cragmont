require "application_system_test_case"

class MyTripsTest < ApplicationSystemTestCase
  test "My trips opens both personal pages by keyboard across phone, tablet and desktop" do
    user = users(:alex)
    signup = create_campsite_signup!(campsite: campsites(:yosemite_a), user: user)
    signup.payments.create!(source: "stripe", status: "paid", amount_cents: 4000, paid_at: Time.current,
      stripe_payment_intent_id: "pi_my_trip_test")
    log_in_as user
    [ 320, 390, 760, 761, 900, 981, 1440 ].each do |width|
      page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: width, height: 800,
        deviceScaleFactor: 1, mobile: width <= 760)
      visit profile_path
      [ [ "Trips and transactions", my_trips_path ], [ "Coordinated trips", coordinated_my_trips_path ] ].each do |label, path|
        if width <= 760
          find("#public-nav-toggle", visible: :all).send_keys(:space)
        else
          tops = all(".public-nav > details > summary", count: 5).map { |summary| summary.native.rect.y }
          assert_in_delta tops.min, tops.max, 2, "Navigation wrapped at #{width}px"
        end
        find(".account-nav > summary").send_keys(:enter)
        find(".my-trips-nav summary").send_keys(:enter)
        links = all(".my-trips-nav a", count: 2)
        assert_equal [ "Trips and transactions", "Coordinated trips" ], links.map(&:text)
        links.each do |link|
          assert_operator link.native.rect.height, :>=, 44
          assert link.evaluate_script("this.getBoundingClientRect().left >= 0 && this.getBoundingClientRect().right <= innerWidth")
        end
        links.first.send_keys(:escape)
        assert_selector ".my-trips-nav:not([open]) summary:focus"
        find(".my-trips-nav summary").send_keys(:enter)
        find(".my-trips-nav a", text: label).send_keys(:enter)
        assert_current_path path
        assert_selector ".my-trips-nav a[aria-current=page][href='#{path}']", visible: :all
        assert_selector "h1.page-title-with-icon", text: label
        assert find("h1").evaluate_script(<<~JS), "Title alignment at #{width}px"
          (() => {
            const [icon, name] = [...this.children].map(child => child.getBoundingClientRect())
            return Math.abs(icon.y + icon.height / 2 - name.y - name.height / 2) < 2 &&
              Math.abs(icon.width - parseFloat(getComputedStyle(this).fontSize)) < 1
          })()
        JS
        assert page.evaluate_script("document.documentElement.scrollWidth <= innerWidth"), "#{label} overflow at #{width}px"
        assert_link "Yosemite Valley Spring", href: trip_path(trips(:yosemite))
        if path == my_trips_path
          assert_text "$40.00"
          find(".user-trip-transaction-item button", text: "View").send_keys(:enter)
          assert_selector "dialog[open]", text: "Payment details"
          page.send_keys(:escape)
          assert_no_selector "dialog[open]"
        else
          assert_link "Manage trip", href: admin_trip_path(trips(:yosemite))
        end
      end
    end
  ensure
    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
  end
end

require "vips"
require "application_system_test_case"
require_relative "../../config/canonical_app_host"

class HowToCaptureTest < ApplicationSystemTestCase
  ANNOTATION_COLOR = "#7045a5".freeze

  teardown { current_window.resize_to(1400, 1000) }

  test "illustrate the campsite choices" do
    current_window.resize_to(1400, 1450)
    log_in_as users(:alex)
    visit admin_trip_path(trips(:yosemite))
    site = "#admin-campsite-#{campsites(:yosemite_a).id}"
    capture("body", "#{site} .confirmed-signups-section button", "site")
    within(site) do
      click_button "Add Participant"
      within("dialog[open]") do
        capture(".signup-modal-content", ".participant-picker-button", "account")
        find(".participant-picker-button").click
        find("button", text: "Sam Lee").click
        capture(".signup-modal-content", "fieldset:last-of-type", "no")
        choose "Yes"
        assert_select "Reason", options: [ "Choose a reason", "Campsite Coordinator", "Other" ]
        capture(".signup-modal-content", "select", "yes")
        select "Other", from: "Reason"
        fill_in "Other reason", with: "Club volunteer"
        click_button "Add Participant"
      end
    end
    assert_text "Date selection and Waiver Link"
    capture(".admin-participant-link-modal .signup-modal-content", ".copy-link-button", "share")
  end

  def capture(region, control, name)
    return unless [ "1", name ].include?(ENV["CAPTURE_HOW_TO"]) || (name != "site" && ENV["CAPTURE_HOW_TO"] == "dialogs")
    area = find(region)
    target = area.find(control)
    # Keep the browser local. Only the displayed example uses the production origin.
    uri = URI(current_url)
    assert_equal "127.0.0.1", uri.host
    assert_equal admin_trip_path(trips(:yosemite)), uri.path
    example = "https://#{CanonicalAppHost::WWW_PUBLIC_DOMAIN}#{uri.path}"
    frame = Rails.root.join("test/support/how_to_browser_frame.html").read
    area.execute_script(<<~JS, example, name, frame)
      const chrome = document.createElement("div")
      chrome.id = "how-to-browser"
      chrome.setAttribute("wide", "")
      if (arguments[1] !== "site") {
        chrome.style.cssText = "position:fixed;left:50%;transform:translateX(-50%);width:1320px;z-index:1000"
      }
      const root = chrome.attachShadow({mode: "open"})
      root.innerHTML = arguments[2]
      root.querySelector(".address span").textContent = arguments[0]
      this.prepend(chrome)
      if (arguments[1] !== "site") {
        const dialog = this.closest("dialog:modal").getBoundingClientRect()
        chrome.style.top = Math.floor(dialog.top - 108 - chrome.offsetHeight) + "px"
      }
    JS
    browser = area.find("#how-to-browser")
    assert_equal "https://www.cragmontclimbing.com/admin/trips/1",
      browser.evaluate_script("this.shadowRoot.querySelector('.address span').textContent")
    assert browser.evaluate_script("this.scrollWidth <= this.clientWidth")
    if name == "yes"
      # Put Chrome's real select picker in the page's top layer for headless capture.
      page.execute_script(<<~JS)
        const style = document.createElement("style")
        style.id = "picker-style"
        style.textContent = "select, select::picker(select) {appearance:base-select!important} select::picker(select) {position-area:bottom span-right;position-try-fallbacks:none} select::picker-icon {display:none} option {padding:10px}"
        document.head.append(style)
      JS
      target.click
      assert_selector "select:open"
    end
    if name == "site"
      target.execute_script(<<~JS)
        const button = this.getBoundingClientRect()
        const arrow = document.createElement("div")
        arrow.id = "how-to-arrow"
        arrow.style.cssText = `
          position:absolute; z-index:1000; pointer-events:none;
          width:154px; height:46px; background:#{ANNOTATION_COLOR};
          left:${button.left + scrollX - 164}px;
          top:${button.top + scrollY + button.height / 2 - 23}px;
          clip-path:polygon(0 39%, 74% 39%, 74% 0, 100% 50%, 74% 100%, 74% 61%, 0 61%);
        `
        document.body.append(arrow)
      JS
    end
    bounds = area.evaluate_script(<<~JS, target, name)
      (function(area, target, name) {
        const rect = area.getBoundingClientRect()
        if (name !== "site") {
          const chrome = area.querySelector("#how-to-browser").getBoundingClientRect()
          const dialog = area.closest("dialog:modal").getBoundingClientRect()
          const menuBottom = name === "yes" ? target.lastElementChild.getBoundingClientRect().bottom : 0
          const bottom = Math.max(dialog.bottom + 108, menuBottom + 40)
          return {x: chrome.left + scrollX, y: chrome.top + scrollY, width: chrome.width, height: Math.ceil(bottom - chrome.top), scale: 1}
        }
        const bottom = target.closest(".confirmed-signups-section").getBoundingClientRect().bottom + 10
        return {x: rect.left + scrollX, y: rect.top + scrollY, width: rect.width, height: bottom - rect.top, scale: 1}
      })(this, arguments[0], arguments[1])
    JS
    # Chrome snaps CSS outlines to whole pixels. Blend the two adjacent
    # widths for a 4.5px stroke without resizing the screenshot or arrow.
    layers = [ 4, 5 ].map do |width|
      target.execute_script("this.style.outline='#{width}px solid #{ANNOTATION_COLOR}'; this.style.outlineOffset='2px'")
      shot = page.driver.browser.execute_cdp("Page.captureScreenshot", clip: bounds, captureBeyondViewport: true)
      Vips::Image.new_from_buffer(Base64.decode64(shot.fetch("data")), "")
    end
    assert_operator (layers.first - layers.last).abs.max, :>, 0
    screenshot = ((layers.first + layers.last) / 2).round(:rint).cast(:uchar)
    Rails.root.join("docs/how_tos/participant").mkpath
    screenshot.pngsave(Rails.root.join("docs/how_tos/participant/#{name}.png").to_s, strip: true)
    if name == "yes"
      target.send_keys(:escape)
      page.execute_script("document.querySelector('#picker-style').remove()")
    end
    page.execute_script("document.querySelector('#how-to-arrow').remove()") if name == "site"
    page.execute_script("document.querySelector('#how-to-browser').remove()")
    target.execute_script("this.style.outline=''")
  end
end

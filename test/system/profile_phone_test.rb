require "application_system_test_case"

class ProfilePhoneTest < ApplicationSystemTestCase
  test "signup and profile format US contact numbers without blocking international input or keyboard edits" do
    check_phone_field(new_registration_path)
    user = users(:sam)
    user.update!(phone: "+14155550123")
    log_in_as user
    visit edit_profile_path
    assert_field "Phone", with: "(415) 555-0123"
    click_button "Update profile"
    assert_current_path profile_path
    assert_text "(415) 555-0123"
    assert_equal "+14155550123", user.reload.phone
    check_phone_field(edit_profile_path)
    fill_in "Phone", with: "6505550197"
    click_button "Update profile"
    assert_current_path profile_path
    assert_text "(650) 555-0197"
  ensure
    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
  end

  private

  def check_phone_field(path)
    [ 320, 390, 1440 ].each do |width|
      page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: width, height: 860,
        deviceScaleFactor: 1, mobile: width <= 760)
      visit path
      assert page.evaluate_script("document.documentElement.scrollWidth <= innerWidth"), "#{path} overflow at #{width}px"
      assert_selector "h1.page-title-with-icon svg[aria-hidden=true]", count: 1
      assert find("h1").evaluate_script(<<~JS), "Heading icon at #{width}px"
        (() => {
          const [icon, name] = [...this.children].map(child => child.getBoundingClientRect())
          return Math.abs(icon.y + icon.height / 2 - name.y - name.height / 2) < 2 &&
            Math.abs(icon.width - parseFloat(getComputedStyle(this).fontSize)) < 1
        })()
      JS
      phone = find("input[type=tel][autocomplete=tel][inputmode=tel]")
      phone.set("")
      phone.send_keys("4155550123")
      assert_equal "(415) 555-0123", phone.value
      phone.send_keys(:backspace)
      assert_equal "(415) 555-012", phone.value
      phone.send_keys("3")
      phone.execute_script("this.setSelectionRange(6, 7)")
      phone.send_keys("6")
      assert_equal "(415) 655-0123", phone.value
      assert_equal 7, phone.evaluate_script("this.selectionStart")
      phone.execute_script("this.setSelectionRange(10, 10)")
      phone.send_keys(:backspace)
      assert_equal "(415) 6550123", phone.value
      phone.send_keys(:backspace)
      assert_equal "(415) 650123", phone.value
      [ "14155550123", "+1 (415) 555-0123", "415.555.0123", "+44 20 7946 0123" ].each do |pasted|
        phone.execute_script(<<~JS, pasted)
          this.value = arguments[0]
          this.dispatchEvent(new InputEvent("input", { bubbles: true, inputType: "insertFromPaste" }))
        JS
        assert_equal pasted.start_with?("+44") ? pasted : "(415) 555-0123", phone.value
      end
    end
  end
end

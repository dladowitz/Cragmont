require "application_system_test_case"

class CancellationFeeTest < ApplicationSystemTestCase
  test "a holder can return and submit the actual cancellation fee from a phone" do
    site = campsites(:yosemite_b)
    site.update!(registered_by: users(:alex))
    record = CampsiteCancellation.create!(campsite: site, holder: users(:alex), requested_by: users(:sam),
      reimbursed_cents: 0, estimated_cents: 0, confirmed_at: Time.current)
    log_in_as(users(:alex))
    [ 1280, 760, 360 ].each do |width|
      page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: width, height: 850, deviceScaleFactor: 1, mobile: width <= 760)
      visit reimbursements_path
      assert_link "Campsite cancellation fees"
      assert page.evaluate_script("document.documentElement.scrollWidth <= window.innerWidth")
      click_link "Campsite cancellation fees"
      assert_field "Cancellation fee"
      assert page.evaluate_script("document.documentElement.scrollWidth <= window.innerWidth")
    end
    fill_in "Cancellation fee", with: "11.25"
    click_button "Submit request"
    assert_text "Pending"
    assert_no_link "Campsite cancellation fees", href: new_reimbursement_path(request_type: "cancellation_fee", campsite_cancellation_id: record.id)
    assert_equal 11.25, record.reload.fee_request.fees_paid
  ensure
    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
  end
end

require "application_system_test_case"
require_relative "../support/paypal_payout_test_helper"

class ReimbursementsTest < ApplicationSystemTestCase
  include PaypalPayoutTestHelper

  test "illustrated choices lead to each request form across layouts" do
    log_in_as users(:sam)
    [ 1440, 760, 360, 320 ].each do |width|
      page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: width, height: 840, deviceScaleFactor: 1, mobile: width <= 760)
      visit reimbursements_path
      assert_selector ".reimbursement-choices a svg[aria-hidden=true][focusable=false]", count: 3
      assert page.evaluate_script("document.documentElement.scrollWidth <= innerWidth")
      all(".reimbursement-choices a").each do |choice|
        assert choice.evaluate_script("this.clientWidth >= this.scrollWidth && this.offsetHeight >= 48")
        assert_operator choice.find("svg").native.rect.width, :>=, 28
      end
      click_link "Campsite cancellation fees"
      assert_text "You have no eligible campsite"
      click_link "Back to reimbursements"
      find("svg.campfire").click
      assert_current_path new_reimbursement_path(request_type: "campsite_registration")
      visit new_reimbursement_path
      find("svg.dining").click
      assert_current_path new_reimbursement_path(request_type: "club_expense")
    end
  ensure
    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
  end

  test "campsite denial stays separate from unsaved review work on desktop and phones" do
    record = users(:sam).reimbursement_requests.create!(campground: campgrounds(:hidden_valley),
      arrival_date: "2026-11-21", checkout_date: "2026-11-24", fees_paid: "49.25")
    log_in_as assign_role(users(:alex), :trip_admin)
    visit edit_admin_campsite_review_path(record, status: "needs_review")
    check "confirm_user"
    fill_in "Fees paid", with: "99"
    [ 1440, 760, 360, 320 ].each do |width|
      page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: width, height: 900, deviceScaleFactor: 1, mobile: width <= 760)
      trigger = find_button("Deny reimbursement")
      cancel = find_link("Cancel").native.rect
      assert_in_delta 72, trigger.native.rect.y - cancel.y - cancel.height, 1
      assert_in_delta cancel.x, trigger.native.rect.x, 1
      assert_in_delta cancel.width, trigger.native.rect.width, 1
      trigger.click
      within("dialog[open]") do
        assert_text "$49.25"
        assert_field "Denial reason"
        assert page.evaluate_script("document.documentElement.scrollWidth <= innerWidth")
        assert find("textarea").evaluate_script("this.required && this === document.activeElement")
        page.send_keys :escape
      end
      assert_no_selector "dialog[open]"
      assert trigger.evaluate_script("this === document.activeElement")
    end
    click_button "Deny reimbursement"
    within("dialog[open]") { click_button "Cancel" }
    assert_checked_field "confirm_user"
    assert_field "Fees paid", with: "99.00"
    assert record.reload.pending?
    click_button "Deny reimbursement"
    fill_in "Denial reason", with: "   "
    click_button "Confirm Denial"
    assert_selector "dialog[open] .form-errors", text: /Denial reason/
    assert record.reload.pending?
    fill_in "Denial reason", with: "Already reimbursed."
    click_button "Confirm Denial"
    assert_current_path admin_campsite_reviews_path(status: "needs_review")
    assert record.reload.denied?
    assert_empty record.confirmed_fields
    assert_equal 4925, record.registration_fee_cents
  ensure
    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
  end

  test "review queue is responsive and separate from payment even with both roles" do
    users(:alex).roles = [ roles(:trip_admin), roles(:finance_admin) ]
    member = users(:sam)
    fields = { campground: campgrounds(:hidden_valley), arrival_date: "2026-11-21", checkout_date: "2026-11-24", fees_paid: "49.25" }
    first = member.reimbursement_requests.create!(**fields, campsite_number: "55")
    second = member.reimbursement_requests.create!(**fields, campsite_number: "77", field_confirmations: first.review_fields.index_with { users(:alex).id })
    log_in_as users(:alex)
    visit admin_campsite_reviews_path
    [ 1440, 1024, 981, 760, 360, 320 ].each do |width|
      page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: width, height: 960, deviceScaleFactor: 1, mobile: width <= 760)
      assert_selector "#reimbursement_request_#{first.id} .status", text: /needs review/i
      assert_selector "#reimbursement_request_#{second.id} .status", text: /needs trip/i
      assert_link "Confirm Campsite Details"
      assert_link "Add to trip"
      assert_no_button "Record manual reimbursement"
      assert page.evaluate_script("document.documentElement.scrollWidth <= innerWidth"), "Overflow at #{width}px"
      assert page.evaluate_script(<<~JS), "Clipped review at #{width}px"
        [...document.querySelectorAll(".request-status-links, .table-wrapper, .confirmation-stack a")].every(node =>
          node.scrollWidth <= node.clientWidth + 1)
      JS
    end
    within(".request-status-links") { click_link "Needs trip" }
    assert_selector "tbody tr", count: 1
    assert_link "Add to trip"
    assert_no_link "Confirm Campsite Details"
    visit admin_reimbursement_requests_path
    assert_selector "tbody tr", count: 1
    assert_no_button "Record manual reimbursement"
    click_link "View details to pay or record reimbursement"
    assert_button "Record manual reimbursement"
    assert_no_link "Add to trip"
    assert_no_link "Confirm Campsite Details"
  ensure
    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
  end

  test "My Finances leads to an accessible expense choice, form, history and finance review" do
    member = users(:sam)
    log_in_as(member)
    find(".account-nav > summary").send_keys(:enter)
    find(".my-finances-nav summary").send_keys(:enter)
    click_link "Reimbursements"
    assert_selector "h2", text: "What did you pay for?"
    assert_responsive_page
    find_link("Campsite registration").send_keys(:tab)
    assert_selector "a:focus", text: "Campsite cancellation fees"
    find_link("Campsite cancellation fees").send_keys(:tab)
    assert_selector "a:focus", text: "Other club expenses"
    find_link("Other club expenses").send_keys(:enter)
    assert_selector "h1", text: "Other club expense"
    assert_field "Description (1,000 character limit)", with: ""
    assert_no_select "Campground"
    assert_selector ".required-marker", count: 3
    assert_selector "label[for=reimbursement_request_receipt_uploads]", exact_text: "Receipt or documentation"
    assert_selector "label[for=reimbursement_request_receipt_uploads] + #receipt-note", exact_text: "Optional but very helpful in a speedy approval."
    assert_selector "input[type=file][aria-describedby='receipt-note receipt-help']"
    assert_selector "input[type=file][multiple]:not([required])"
    assert_responsive_page

    description = "Holiday party supplies and food for the club social — #{"A" * 125}"
    fill_in "Expense date", with: Date.new(2026, 7, 2)
    fill_in "Amount paid", with: "35.40"
    fill_in "Who did you pay?", with: "Summit Market"
    fill_in "Description", with: "  "
    click_button "Submit request"
    assert_selector ".form-errors", text: /Description/
    assert_field "Expense date", with: "2026-07-02"
    assert_field "Amount paid", with: "35.40"
    assert_field "Who did you pay?", with: "Summit Market"
    fill_in "Description", with: description
    attach_file "Receipt or documentation", [ Rails.root.join("public/icon.png").to_s ]
    click_button "Submit request"
    assert_current_path reimbursements_path
    assert_selector "td[data-label=Expense] strong", exact_text: "Summit Market"
    assert_selector "td[data-label=Expense] strong + div", exact_text: description
    assert_no_selector "td", text: "Other club expense"
    assert_selector "td[data-label=Date]", exact_text: "7/2/26"
    assert_text "$35.40"
    assert_responsive_page
    click_link "Image 1"
    assert_selector "dialog[open] img" do |img|
      img.evaluate_script("this.naturalWidth > 0")
    end
    find("dialog[open] button", text: "Close").send_keys(:escape)
    assert_no_selector "dialog[open]"

    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
    find(".account-nav summary").send_keys(:enter)
    click_button "Log out"
    assert_no_selector ".account-nav"
    log_in_as(assign_role(users(:alex), :finance_admin))
    visit admin_reimbursement_requests_path
    assert_selector "td.expense-description strong", exact_text: "Summit Market"
    assert_selector "td.expense-description strong + div", exact_text: description
    assert_responsive_page
    assert_no_text "of 5 confirmed"
    click_link "View details"
    assert_no_selector ".confirmation-row, .confirmation-admins, [data-request-review-target=status]"
    assert_selector ".confirmation-preview img"
    assert_button "Record manual reimbursement"
    assert_selector ".reimbursement-details dd", exact_text: "Cragmont Climbing: #{description}"
    assert_selector ".reimbursement-details dd", exact_text: "Summit Market"
    assert_selector ".reimbursement-details dd", exact_text: "$35.40"
    assert_no_selector ".reimbursement-details form, .reimbursement-details input, .reimbursement-details textarea", visible: :all
    assert_no_button "Save"
    assert_button "Deny Reimbursement"
    assert_no_text "Campsite added"
    assert_responsive_page
    click_link "Back to requests"
    assert_link "View details"
    assert_text "$35.40"
    assert_no_link "Add to trip"
    assert_empty member.reimbursement_requests.sole.field_confirmations
  ensure
    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
  end

  test "a multi-page scanned PDF submits once on the new club expense form without a payout account" do
    member = users(:sam)
    assert_nil member.payout_destination
    log_in_as(member)
    visit new_reimbursement_path(request_type: "club_expense")
    assert_text "You haven’t set up a Venmo or PayPal reimbursement account yet."
    fill_in "Expense date", with: Date.new(2026, 7, 2)
    fill_in "Amount paid", with: "35.40"
    fill_in "Who did you pay?", with: "Summit Market"
    fill_in "Description", with: "Club dinner"
    Tempfile.create([ "summer dinner receipt", ".pdf" ], binmode: true) do |file|
      scan = Vips::Image.gaussnoise(1800, 1800, mean: 200, sigma: 25).cast(:uchar).write_to_buffer(".png")
      pdf = Prawn::Document.new(compress: true)
      pdf.text "Summit Market - itemized receipt"
      pdf.image StringIO.new(scan), fit: [ 480, 480 ]
      pdf.start_new_page
      pdf.text "Payment received July 2, 2026 - $35.40"
      file.write(pdf.render)
      file.flush
      assert_includes 2.megabytes..5.megabytes, file.size
      attach_file "Receipt or documentation", file.path
      assert_selector ".selected-receipts li", count: 1
      assert_difference [ "ReimbursementRequest.count", "ActiveStorage::Attachment.count" ], 1 do
        click_button "Submit request"
        assert_current_path reimbursements_path
        assert_text "On belay! Your club expense was submitted for review."
      end
      expense = member.reimbursement_requests.sole
      receipt = expense.receipts_attachments.sole
      assert_equal "application/pdf", receipt.content_type
      assert_equal file.size, receipt.byte_size
      assert_equal File.binread(file.path), receipt.download
      assert_selector "td[data-label=Attachments] a[target=_blank]", exact_text: "Image 1"
      assert expense.pending?
    end
  end

  test "PDF receipts open separately in member history and inline alongside images on the read-only expense screen" do
    member = users(:sam)
    log_in_as(member)
    visit new_reimbursement_path(request_type: "club_expense")
    fill_in "Expense date", with: Date.new(2026, 7, 2)
    fill_in "Amount paid", with: "35.40"
    fill_in "Description", with: "Club dinner"
    Tempfile.create([ "club-dinner", ".pdf" ], binmode: true) do |file|
      file.write(Prawn::Document.new { |pdf| pdf.text "Club dinner receipt" }.render)
      file.flush
      attach_file "Receipt or documentation", [ Rails.root.join("public/icon.png").to_s, file.path,
        Rails.root.join("app/assets/images/trip-reports/2026-08-14-tuolumne.jpg").to_s ]
      click_button "Submit request"
      assert_current_path reimbursements_path
    end
    record = member.reimbursement_requests.sole
    pdf = record.receipts_attachments.find { |file| file.content_type == "application/pdf" }
    [ 1440, 360 ].each do |width|
      page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: width, height: 900, deviceScaleFactor: 1, mobile: width <= 760)
      assert_equal [ "Image 1", "Image 2", "Image 3" ], all("td[data-label=Attachments] a", count: 3).map(&:text)
      assert_selector "td[data-label=Attachments] a[aria-label='Image 2 (PDF), opens in a new tab']", exact_text: "Image 2"
      assert page.evaluate_script("document.documentElement.scrollWidth <= innerWidth")
    end
    assert_pdf_tab(receipt_reimbursement_path(record, pdf), label: "Image 2")
    click_link "Image 3"
    assert_selector "dialog[open] img[alt='Image 3 for Club dinner']"
    click_button "Close"
    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
    Capybara.reset_sessions!
    log_in_as(assign_role(users(:alex), :finance_admin))
    visit edit_admin_reimbursement_request_path(record)
    assert_equal [ "Receipt 1", "Receipt 2 (PDF)", "Receipt 3" ], all(".expense-receipts figcaption strong", count: 3).map(&:text)
    assert_selector ".confirmation-preview img[alt='Receipt 1 for Club dinner']"
    assert_selector ".confirmation-preview img[alt='Receipt 3 for Club dinner']"
    assert_no_field "Amount paid"
    assert_selector "iframe[title='Receipt 2 (PDF)']"
    assert_button "Record manual reimbursement"
    assert_pdf_tab(receipt_admin_reimbursement_request_path(record, pdf), label: "Open PDF")
    assert_selector ".reimbursement-details dd", exact_text: "$35.40"
  ensure
    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
  end

  test "finance sees multiple inline PDF receipts without opening a new tab" do
    record = users(:sam).reimbursement_requests.create!(request_type: "club_expense", expense_date: "2026-07-02",
      description: "Dinner and supplies", paid_to: "Summit Market", fees_paid: "35.40")
    2.times do |index|
      pdf = Prawn::Document.new
      pdf.text "Summit Market", size: 26
      pdf.text "Receipt #{index + 1} for the club dinner", size: 18
      pdf.text "July 2, 2026 - Payment received", size: 16
      pdf.start_new_page
      pdf.text "Receipt #{index + 1} - itemized charges", size: 22
      record.receipts.attach(io: StringIO.new(pdf.render), filename: "receipt-#{index}.pdf", content_type: "application/pdf")
    end
    log_in_as(assign_role(users(:alex), :finance_admin))
    visit edit_admin_reimbursement_request_path(record)
    assert_selector ".expense-receipts a", exact_text: "Open PDF", count: 2
    assert_button "Record manual reimbursement"
    frames = all(".expense-receipts iframe", count: 2)
    frames.each_with_index do |frame, index|
      page.scroll_to(frame, align: :center)
      assert_selector "iframe[title='Receipt #{index + 1} (PDF)']" do |viewer|
        viewer.evaluate_script("this.contentDocument?.contentType === 'application/pdf' && this.contentDocument.readyState === 'complete'")
      end
    end
    [ 1440, 820, 760, 360, 320 ].each do |width|
      page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: width, height: 900, deviceScaleFactor: 1, mobile: width <= 760)
      assert page.evaluate_script("document.documentElement.scrollWidth <= innerWidth"), "Page overflow at #{width}px"
      assert frames.all? { |frame| frame.evaluate_script("this.getBoundingClientRect().right <= innerWidth && this.clientHeight > 300") }
    end
  ensure
    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
  end

  test "member edits keep the payee first, preserve receipts on errors and remove them only on save" do
    member = users(:sam)
    record = member.reimbursement_requests.create!(request_type: "club_expense", expense_date: "2026-06-30",
      description: "Snacks for the club", paid_to: "Summit Market", fees_paid: "12.34")
    record.receipts.attach(io: File.open(Rails.root.join("public/icon.png")), filename: "snacks.png")
    log_in_as(member)
    visit reimbursements_path
    assert_no_link "Edit"
    find_link("Summit Market").send_keys(:enter)
    assert_selector "dialog[open] h2:focus", text: "Reimbursement details"
    assert_selector "dialog[open] dd", text: "Snacks for the club"
    assert_selector "dialog[open] dd", text: "$12.34"
    assert_selector "dialog[open] dd", text: "Pending"
    find_link("Edit").send_keys(:enter)
    assert_selector "dialog[open] h2:focus", text: "Edit club expense"
    assert_current_path reimbursements_path
    assert_field "Who did you pay?", with: "Summit Market"
    assert_field "Description (1,000 character limit)", with: record.description
    assert_field "Expense date", with: "2026-06-30"
    assert_no_select "Campground"
    assert_responsive_page
    check "Remove receipt 1"
    click_button "Cancel"
    assert_no_selector "dialog[open]"
    assert_selector ".reimbursement-title:focus"
    assert_current_path reimbursements_path
    click_link "Summit Market"
    click_link "Edit"
    assert_unchecked_field "Remove receipt 1"
    check "Remove receipt 1"
    fill_in "Who did you pay?", with: "Valley Foods"
    fill_in "Description", with: "    "
    attach_file "Receipts (optional)", Rails.root.join("public/icon.png").to_s
    click_button "Save changes"
    assert_selector "dialog[open] .form-errors:focus", text: /Description/
    assert_field "Who did you pay?", with: "Valley Foods"
    assert_checked_field "Remove receipt 1"
    assert_equal "snacks.png", record.reload.receipts_attachments.sole.filename.to_s
    assert_equal [ "icon.png" ], selected_receipts
    assert_selector ".selected-receipts li", text: "icon.png"
    fill_in "Description", with: "Dinner"
    click_button "Save changes"
    assert_no_selector "dialog[open]"
    assert_current_path reimbursements_path
    assert_selector "td[data-label=Expense] strong", exact_text: "Valley Foods"
    assert_selector "td[data-label=Expense] strong + div", exact_text: "Dinner"
    assert_equal "icon.png", record.reload.receipts_attachments.sole.filename.to_s
  ensure
    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
  end

  test "a rejected mixed selection keeps the valid files and validates the remaining uploads on every retry" do
    member = users(:sam)
    log_in_as(member)
    page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: 360, height: 840, deviceScaleFactor: 1, mobile: true)
    visit new_reimbursement_path(request_type: "club_expense")
    fill_in "Expense date", with: Date.new(2026, 7, 2)
    fill_in "Amount paid", with: "35.40"
    fill_in "Description", with: "   "
    Dir.mktmpdir do |dir|
      pdf = File.join(dir, "dinner.pdf")
      invalid = File.join(dir, "invalid.pdf")
      File.binwrite(pdf, Prawn::Document.new { |doc| doc.text "Dinner" }.render)
      File.binwrite(invalid, "not a PDF")
      attach_file "Receipt or documentation", [ Rails.root.join("public/icon.png").to_s, pdf, invalid ]
      assert_selector ".selected-receipts li", count: 3
      assert_no_difference [ "ReimbursementRequest.count", "ActiveStorage::Blob.count" ] do
        click_button "Submit request"
        assert_selector ".form-errors:focus", text: /Description/
        assert_selector ".form-errors", text: /Receipts/
        assert_equal %w[icon.png dinner.pdf invalid.pdf], selected_receipts
        fill_in "Description", with: "Club dinner"
        click_button "Submit request"
        assert_no_selector ".form-errors", text: /Description/
        assert_selector ".form-errors:focus", text: /Receipts/
        assert_selector ".selected-receipts li", count: 3
      end
      within ".selected-receipts li", text: "invalid.pdf" do
        click_button "Remove"
      end
      assert_equal %w[icon.png dinner.pdf], selected_receipts
      assert_no_text "invalid.pdf"
      assert page.evaluate_script("document.documentElement.scrollWidth <= innerWidth")
      click_button "Submit request"
      assert_current_path reimbursements_path
    end
    assert_equal %w[dinner.pdf icon.png], member.reimbursement_requests.sole.receipts_attachments.map { |r| r.filename.to_s }.sort
  ensure
    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
  end

  test "a standalone edit retry keeps a saved receipt and one new upload without duplicating either" do
    member = users(:sam)
    record = member.reimbursement_requests.create!(request_type: "club_expense", expense_date: "2026-06-30",
      description: "Food", fees_paid: "12.34")
    record.receipts.attach(io: File.open(Rails.root.join("public/icon.png")), filename: "saved.png")
    original = record.receipts_attachments.sole
    log_in_as(member)
    visit edit_reimbursement_path(record)
    assert_no_selector "#receipt-note"
    fill_in "Description", with: "   "
    attach_file "Receipts (optional)", Rails.root.join("public/icon.png").to_s
    click_button "Save changes"
    assert_selector ".form-errors:focus", text: /Description/
    assert_equal [ "icon.png" ], selected_receipts
    assert_unchecked_field "Remove receipt 1"
    assert_link "saved.png"
    fill_in "Description", with: "Campfire snacks"
    click_button "Save changes"
    assert_current_path reimbursements_path
    assert_equal 2, record.reload.receipts.count
    assert_includes record.receipts_attachments, original
    assert_equal %w[icon.png saved.png], record.receipts_attachments.map { |r| r.filename.to_s }.sort
  end

  test "editing a Recreation.gov request requires a new receipt only when replacing the last one" do
    member = users(:sam)
    record = member.reimbursement_requests.build(campground: campgrounds(:upper_pines), arrival_date: "2026-07-01",
      checkout_date: "2026-07-03", fees_paid: "45.25", campsite_number: "7", registration_number: "R-17")
    record.receipts.attach(io: File.open(Rails.root.join("public/icon.png")), filename: "old.png")
    record.save!
    log_in_as(member)
    visit reimbursements_path
    click_link "Upper Pines"
    within "dialog.reimbursement-dialog[open]" do
      assert_text "Yosemite National Park"
      assert_text "R-17"
      assert_text record.arrival_date.to_fs(:long)
      assert_text record.checkout_date.to_fs(:long)
      click_link "Receipt 1"
      assert_selector "dialog.help-image-modal[open] img"
      find("dialog.help-image-modal[open] button", text: "Close").send_keys(:escape)
      assert_no_selector "dialog.help-image-modal[open]"
    end
    click_link "Edit"
    assert_select "Campground", selected: "Upper Pines — Yosemite National Park"
    assert_field "Campsite #", with: "7"
    assert_field "Registration #", with: "R-17"
    assert_selector "input[type=file]:not([required])"
    assert_responsive_page
    check "Remove receipt 1"
    assert_selector "input[type=file][required]"
    assert_selector "form .required-marker", count: 7
    select "Hidden Valley — Joshua Tree National Park", from: "Campground"
    assert_selector "input[type=file]:not([required])"
    select "Upper Pines — Yosemite National Park", from: "Campground"
    uncheck "Remove receipt 1"
    assert_selector "input[type=file]:not([required])"
    check "Remove receipt 1"
    fill_in "Campsite #", with: "17B"
    attach_file "Confirmation receipts", Rails.root.join("public/icon.png").to_s
    click_button "Save changes"
    assert_no_selector "dialog[open]"
    assert_current_path reimbursements_path
    assert_text "Campsite #17B"
    assert_equal "icon.png", record.reload.receipts_attachments.sole.filename.to_s
  ensure
    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
  end

  test "locked history opens full details without editing and returns focus to the selected title" do
    member = users(:sam)
    member.reimbursement_requests.create!(request_type: "club_expense", expense_date: "2026-06-30",
      description: "Firewood", fees_paid: "12.34", status: :paid)
    member.reimbursement_requests.create!(request_type: "club_expense", expense_date: "2026-06-30",
      description: "Picnic", paid_to: "Valley Foods", fees_paid: "12.34", status: :denied, denial_reason: "Already paid")
    member.reimbursement_requests.create!(campground: campgrounds(:hidden_valley), campsite: campsites(:yosemite_a),
      arrival_date: "2026-07-01", checkout_date: "2026-07-03", fees_paid: "45.25", registration_number: "REG-44")
    log_in_as(member)
    visit reimbursements_path
    [ 360, 1366 ].each do |width|
      page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: width, height: 720, deviceScaleFactor: 1, mobile: width < 760)
      { "Firewood" => "Paid", "Valley Foods" => "Already paid", "Hidden Valley" => "added to a trip" }.each do |name, detail|
        find_link(name).send_keys(:enter)
        within "dialog.reimbursement-dialog[open]" do
          assert_text detail
          assert_no_selector "form, a[href$='/edit']", wait: 0
          assert_selector "h2:focus", text: "Reimbursement details"
          assert find(".signup-modal-content").evaluate_script("this.scrollWidth <= this.clientWidth")
          if width == 360
            click_button "Close"
          else
            find("h2:focus").send_keys(:escape)
          end
        end
        assert_no_selector "dialog[open]"
        # The browser restores focus before the close handler clears the previous frame.
        assert_no_selector "turbo-frame#reimbursement_detail[src]", visible: :all
        assert_selector "a:focus", text: name
        assert_current_path reimbursements_path
      end
    end
  ensure
    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
  end

  test "a member can cancel and then withdraw directly from campsite details without editing" do
    member = users(:sam)
    record = member.reimbursement_requests.create!(campground: campgrounds(:hidden_valley),
      arrival_date: "2026-07-01", checkout_date: "2026-07-03", fees_paid: "45.25")
    log_in_as(member)
    visit reimbursements_path
    click_link "Hidden Valley"
    within "dialog.reimbursement-dialog[open]" do
      assert_link "Edit"
      assert_no_field "Fees Paid"
      click_button "Withdraw request"
      within ".withdrawal-dialog[open]" do
        assert_text "Hidden Valley"
        assert_text "$45.25"
        click_button "Cancel"
      end
      assert_no_selector ".withdrawal-dialog[open]"
      assert_link "Edit"
      assert record.reload.pending?
      find_button("Withdraw request").send_keys(:enter)
      within ".withdrawal-dialog[open]" do
        click_button "Withdraw request"
      end
    end
    assert_current_path reimbursements_path(status: "withdrawn")
    assert record.reload.withdrawn?
    click_link "Hidden Valley"
    within ".reimbursement-dialog[open]" do
      assert_text "Withdrawn"
      assert_no_button "Withdraw request"
      assert_no_link "Edit"
    end
  end

  test "withdrawal confirms the saved expense, preserves unsaved edits on cancel and keeps the original receipts" do
    member = users(:sam)
    expense = member.reimbursement_requests.create!(request_type: "club_expense", expense_date: "2026-06-30",
      description: "Club dinner", paid_to: "Valley Foods", fees_paid: "12.34")
    expense.receipts.attach(io: File.open(Rails.root.join("public/icon.png")), filename: "dinner.png")
    log_in_as(member)
    page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: 360, height: 740, deviceScaleFactor: 1, mobile: true)
    visit reimbursements_path
    click_link "Valley Foods"
    click_link "Edit"
    fill_in "Description", with: "Draft dinner"
    fill_in "Amount paid", with: ""
    check "Remove receipt 1"
    attach_file "Receipts (optional)", Rails.root.join("public/icon.png").to_s
    find_button("Withdraw request").send_keys(:enter)
    within "dialog.withdrawal-dialog[open]" do
      assert_text "Club dinner"
      assert_text "$12.34"
      assert_no_text "Draft dinner"
      assert_selector "button:focus", text: "Cancel"
      assert find(".confirmation-modal-content").evaluate_script("this.scrollWidth <= this.clientWidth")
      click_button "Cancel"
    end
    assert_no_selector ".withdrawal-dialog[open]"
    assert_selector "dialog.reimbursement-dialog[open] button:focus", text: "Withdraw request"
    assert_field "Description", with: "Draft dinner"
    assert_checked_field "Remove receipt 1"
    assert_equal 1, find("input[type=file]", visible: :all).evaluate_script("this.files.length")
    assert expense.reload.pending?
    click_button "Withdraw request"
    within "dialog.withdrawal-dialog[open]" do
      find_button("Cancel").send_keys(:escape)
    end
    assert_no_selector ".withdrawal-dialog[open]"
    assert_selector ".reimbursement-dialog[open]"
    click_button "Withdraw request"
    within "dialog.withdrawal-dialog[open]" do
      click_button "Withdraw request"
    end
    assert_current_path reimbursements_path(status: "withdrawn")
    assert_selector ".request-status-links a[aria-current=page]", text: "Withdrawn"
    assert expense.reload.withdrawn?
    assert_equal "dinner.png", expense.receipts_attachments.sole.filename.to_s
    click_link "Valley Foods"
    within "dialog.reimbursement-dialog[open]" do
      assert_text "Club dinner"
      assert_text "$12.34"
      assert_text "Withdrawn"
      assert_link "Receipt 1"
      assert_no_link "Edit"
      assert_no_button "Withdraw request"
    end
  ensure
    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
  end

  test "the standalone edit page can withdraw a campsite with invalid unsaved fields" do
    member = users(:sam)
    record = member.reimbursement_requests.create!(campground: campgrounds(:hidden_valley),
      arrival_date: "2026-07-01", checkout_date: "2026-07-03", fees_paid: "45.25")
    log_in_as(member)
    visit edit_reimbursement_path(record)
    fill_in "Fees Paid", with: "0"
    click_button "Withdraw request"
    within ".withdrawal-dialog[open]" do
      assert_text "Hidden Valley"
      assert_text "$45.25"
      click_button "Withdraw request"
    end
    assert_current_path reimbursements_path(status: "withdrawn")
    assert_select "Status", selected: "Withdrawn"
    assert record.reload.withdrawn?
    assert_equal 4525, record.registration_fee_cents
  end

  test "long descriptions wrap without splitting dates in mixed history at every width" do
    member = users(:sam)
    description = ("Food and supplies for the annual club gathering. " * 5).strip
    ReimbursementRequest::STATUSES.each do |status|
      common = { status: status, created_at: Time.utc(2026, 9, 26, 4), fees_paid: "135.49" }
      common[:denial_reason] = "Duplicate" if status == "denied"
      member.reimbursement_requests.create!(common.merge(request_type: "club_expense", expense_date: "2026-11-19",
        paid_to: ("Summit Market" if %w[pending paid].include?(status)), description: description))
      member.reimbursement_requests.create!(common.merge(campground: campgrounds(:hidden_valley),
        arrival_date: "2026-11-20", checkout_date: "2026-11-22", campsite_number: "17B"))
    end
    log_in_as(member)
    visit reimbursements_path(status: "all")
    assert_selector "td[data-label=Submitted] time", text: "9/25/26", count: 8
    assert_text "Arrival · 11/20/26"
    assert_text "Checkout · 11/22/26"
    assert_text "11/19/26"
    assert_selector ".club-expense-summary strong + div", exact_text: description, count: 2
    assert_selector ".club-expense-summary strong:only-child a", exact_text: description, count: 2
    [ 1440, 1100, 1024, 820, 768, 761, 760, 390, 375, 361, 360, 320 ].each do |width|
      page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: width, height: 900, deviceScaleFactor: 1, mobile: width <= 760)
      assert page.evaluate_script("document.documentElement.scrollWidth <= innerWidth"), "Page overflow at #{width}px"
      assert page.evaluate_script(<<~JS), "Long expenses should wrap in the available space at #{width}px"
        [...document.querySelectorAll(".club-expense-summary")].every(summary => {
          const text = summary.querySelector("strong + div") || summary.querySelector("a")
          const style = getComputedStyle(summary)
          const height = Math.min(text.scrollHeight, 4 * parseFloat(getComputedStyle(text).lineHeight))
          return summary.scrollWidth <= summary.clientWidth && Math.abs(text.clientHeight - height) <= 1 &&
            (innerWidth <= 760 ? style.maxWidth === "none" : summary.clientWidth <= 24 * parseFloat(style.fontSize))
        })
      JS
      assert page.evaluate_script(<<~JS), "Table overflow at #{width}px"
        [...document.querySelectorAll(".reimbursement-request-group table")].every(table =>
          table.scrollWidth <= table.clientWidth && table.getBoundingClientRect().right <= innerWidth)
      JS
      assert page.evaluate_script(<<~JS), "Expense should be first and Submitted last at #{width}px"
        [...document.querySelectorAll(".reimbursement-request-group tbody tr")].every(row => {
          const cells = Array.from(row.cells)
          return cells[0].dataset.label === "Expense" && cells.at(-1).dataset.label === "Submitted" &&
            cells.slice(1).every((cell, i) => {
              const before = cells[i].getBoundingClientRect()
              const after = cell.getBoundingClientRect()
              return innerWidth <= 760 ? before.bottom <= after.top + 1 : before.right <= after.left + 1
            })
        })
      JS
      lines = page.evaluate_script(<<~JS)
        [...document.querySelectorAll(".reimbursement-request-group td:is([data-label=Submitted], [data-label=Date])")].flatMap(cell => {
          const bounds = cell.getBoundingClientRect()
          const walker = document.createTreeWalker(cell, NodeFilter.SHOW_TEXT)
          const result = []
          while (walker.nextNode()) {
            if (!walker.currentNode.textContent.trim()) continue
            const range = document.createRange()
            range.selectNodeContents(walker.currentNode)
            const boxes = [...range.getClientRects()].filter(box => box.width > 0)
            result.push(boxes.length === 1 && boxes[0].left >= bounds.left - 1 && boxes[0].right <= bounds.right + 1)
          }
          return result
        })
      JS
      assert_equal [ true ] * (5 * ReimbursementRequest::STATUSES.size), lines, "Dates wrapped or clipped at #{width}px"
    end
  ensure
    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
  end

  test "the member reimbursement details heading fits on one line with a centered banknote" do
    user = users(:sam)
    record = user.reimbursement_requests.create!(campground: campgrounds(:hidden_valley),
      arrival_date: "2026-11-21", checkout_date: "2026-11-24", fees_paid: "49.25")
    log_in_as user
    visit reimbursement_path(record)
    assert_title "Reimbursement details", exact: true
    [ 320, 344, 360, 361, 375, 390, 430, 480, 760, 1440 ].each do |width|
      page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: width, height: 800, deviceScaleFactor: 1, mobile: width <= 760)
      title = find("h1.page-title-with-icon")
      label = title.find("span", exact_text: "Reimbursement details")
      icon = title.find("svg.account-banknote[aria-hidden=true][focusable=false]").native.rect
      font = label.native.css_value("font-size").to_f
      assert_in_delta label.native.css_value("line-height").to_f, label.native.rect.height, 1, "Title wraps at #{width}px"
      assert_in_delta font * 0.72, icon.height, 1.5
      assert_in_delta label.native.rect.y + label.native.rect.height / 2, icon.y + icon.height / 2, 1
      assert_operator icon.x + icon.width, :<, label.native.rect.x
      assert_in_delta 32, font, 0.1 if width >= 760
      assert page.evaluate_script("document.documentElement.scrollWidth <= innerWidth")
    end
  ensure
    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
  end

  test "club expense previews keep short text intact and open the complete description by keyboard" do
    member = users(:sam)
    records = create_expense_previews(member)
    description = records.first.description
    log_in_as(member)
    [ 1440, 760, 360 ].each do |width|
      page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: width, height: 900, deviceScaleFactor: 1, mobile: width <= 760)
      visit reimbursements_path
      [ find_link("Firewood"), find(".club-expense-summary > div", exact_text: "Snacks") ].each do |text|
        assert text.evaluate_script("this.scrollHeight === this.clientHeight")
      end
      records.each do |record|
        link = find_link(href: reimbursement_path(record))
        preview = record.paid_to.present? ? find(".club-expense-summary > div", exact_text: description) : link
        assert_preview_lines(preview, limit: 4, expect_overflow: width != 760)
        link.send_keys(:enter)
        full = find("dialog[open] .reimbursement-details dd", exact_text: description)
        assert full.evaluate_script("this.scrollHeight === this.clientHeight")
        find("dialog[open] button", text: "Close").send_keys(:escape)
        assert_selector "a.reimbursement-title:focus[href='#{reimbursement_path(record)}']"
      end
      visit reimbursement_path(records.first)
      assert_selector ".reimbursement-details dd", exact_text: description
    end
  ensure
    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
  end

  test "members see a large saved identifier with only the wallet label in bold" do
    member = users(:sam)
    log_in_as(member)
    visit reimbursements_path
    assert_selector ".reimbursement-account-warning"
    assert_link "Add reimbursement account", href: edit_profile_payout_destination_path
    assert_selector "main a[href='#{edit_profile_payout_destination_path}']", count: 1
    assert_no_selector ".reimbursement-account .payout-destination-value"
    assert_account_panels
    destination = member.build_payout_destination(confirmed_at: Time.current)
    [
      { wallet: "venmo", identifier: "club-test-climber" },
      { wallet: "venmo", identifier: "+14155550123", venmo_recipient_type: "PHONE" },
      { wallet: "paypal", identifier: "+14155550123", paypal_recipient_type: "PHONE" },
      { wallet: "paypal", identifier: "#{"a" * 60}@example.test", paypal_recipient_type: "EMAIL" }
    ].each do |attributes|
      destination.update!(attributes)
      identifier = destination.reload.recipient_type == "PHONE" ? "(415) 555-0123" : destination.display_identifier
      label = "#{PayoutDestination::WALLETS.fetch(destination.wallet)}:"
      visit reimbursements_path
      assert_no_selector ".reimbursement-account-warning"
      assert_link "Edit reimbursement account", href: edit_profile_payout_destination_path
      assert_account_panels if destination.wallet == "paypal" && destination.recipient_type == "PHONE"
      line = find(".reimbursement-account .payout-destination-value")
      assert_equal "#{label} #{identifier}", line.evaluate_script("this.textContent")
      assert_equal label, line.find("strong").text
      [ 1440, 760, 360, 320 ].each do |width|
        page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: width, height: 900, deviceScaleFactor: 1, mobile: width <= 760)
        assert_operator line.native.css_value("font-size").to_f, :>=, 22
        assert_equal "400", line.native.css_value("font-weight")
        assert_equal "700", line.find("strong").native.css_value("font-weight")
        assert line.evaluate_script("this.scrollWidth <= this.clientWidth && this.getBoundingClientRect().right <= innerWidth")
        assert page.evaluate_script("document.documentElement.scrollWidth <= innerWidth")
      end
    end
  ensure
    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
  end

  test "the reimbursement account appears above the request history at every width" do
    user = users(:sam)
    user.create_payout_destination!(wallet: "paypal", identifier: "wallet@example.com", confirmed_at: Time.current)
    user.reimbursement_requests.create!(campground: campgrounds(:hidden_valley),
      arrival_date: "2026-07-01", checkout_date: "2026-07-03", fees_paid: "45.25")
    log_in_as(user)
    visit reimbursements_path
    [ 360, 760, 1440 ].each do |width|
      page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: width, height: 900, deviceScaleFactor: 1, mobile: false)
      account = find(".reimbursement-account", text: "wallet@example.com").native.rect
      assert_operator account.y + account.height, :<=, find(".reimbursement-request-group").native.rect.y
      assert page.evaluate_script("document.documentElement.scrollWidth <= innerWidth")
      if width == 360
        within(".request-status-links") { click_link "Paid" }
        assert_current_path reimbursements_path(status: "paid")
        assert_text "No paid reimbursement requests."
        assert_text "wallet@example.com"
        within(".request-status-links") { click_link "All" }
        assert_current_path reimbursements_path(status: "all")
      end
    end
    select "Pending", from: "Status"
    assert_current_path reimbursements_path(status: "pending")
    assert_selector ".reimbursement-request-group h2", text: "Pending"
  ensure
    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
  end

  test "mobile history filters keep their position even when every expense disappears" do
    user = users(:sam)
    3.times do |day|
      user.reimbursement_requests.create!(request_type: "club_expense", expense_date: Date.new(2026, 7, day + 1),
        paid_to: "Granite Market", description: "Coffee and snacks for the club meeting", fees_paid: "35.40")
    end
    log_in_as(user)
    visit reimbursements_path
    [ 320, 541, 760, 390 ].each do |width|
      page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: width, height: 740, deviceScaleFactor: 1, mobile: true)
      filters = find(".request-status-links")
      assert_selector ".request-status-links .button", count: 5
      assert_selector ".request-status-links .button.secondary", count: 4
      assert filters.evaluate_script("this.scrollWidth <= this.clientWidth && parseFloat(getComputedStyle(this).gap) >= 8")
      assert filters.evaluate_script("Array.from(this.children).every(a => a.clientWidth >= a.scrollWidth && a.offsetHeight >= 44)")
      assert page.evaluate_script("document.documentElement.scrollWidth <= innerWidth")
    end

    filters = find(".request-status-links")
    filters.execute_script("window.scrollBy(0, this.getBoundingClientRect().top - 80)")
    position = page.evaluate_script("scrollY")
    assert_operator position, :>, 0
    %w[Paid Denied Withdrawn Pending All].each do |status|
      find(".request-status-links a", text: status).click
      assert_current_path reimbursements_path(status: status.downcase)
      assert_selector ".request-status-links a[aria-current=page]:focus", text: status
      assert_selector ".request-status-links .button:not(.secondary)", count: 1
      assert_equal 1, all(".request-status-links .button.secondary", count: 4).map { |button| button.native.css_value("color") }.uniq.size
      assert_in_delta position, page.evaluate_script("scrollY"), 1
    end
    assert_selector ".reimbursement-request-group tbody tr", count: 3
    first(".reimbursement-title").click
    assert_selector "dialog[open]", text: "Granite Market"
    page.send_keys(:escape)
    assert_no_selector "dialog[open]"
  ensure
    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
  end

  test "finance can filter requests directly on mobile and keep the status on desktop" do
    users(:alex).roles = [ roles(:platform_admin) ]
    log_in_as(users(:alex))
    visit admin_reimbursement_requests_path
    browser = page.driver.browser
    [ 320, 360, 375, 393, 441, 540, 541, 760 ].each do |width|
      browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: width, height: 844, deviceScaleFactor: 1, mobile: true)
      assert_no_select "Status"
      assert_selector ".panel-header h2 + p", text: /Members and trip participants/ do |description|
        description.evaluate_script("this.scrollWidth <= this.clientWidth && this.getBoundingClientRect().right <= innerWidth")
      end
      links = find(".request-status-links")
      assert links.evaluate_script("this.scrollWidth <= this.clientWidth"), "Status filters overflow at #{width}px"
      within links do
        assert_selector "a[aria-current=page]", text: "Pending"
        assert_selector "a[aria-current=page] + span", text: "0 requests"
        all("a", count: 5).each do |link|
          assert_operator link.native.rect.height, :>=, 44
          assert_operator link.native.rect.width, :>=, 44
        end
      end
      assert page.evaluate_script("document.documentElement.scrollWidth <= innerWidth")
    end
    find(".request-status-links a", text: "Paid").send_keys(:enter)
    assert_current_path admin_reimbursement_requests_path(status: "paid")
    assert_selector ".request-status-links a[aria-current=page]", text: "Paid"
    assert_selector ".request-filter-current span", text: "0 requests"
    browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
    assert_no_selector ".request-status-links"
    assert_select "Status", selected: "Paid"
    filter = find_field("Status").native.rect
    total = find("select#status + output", text: "0 requests").native.rect
    assert_in_delta filter.x + filter.width + 12, total.x, 1
    assert_in_delta filter.y + filter.height / 2.0, total.y + total.height / 2.0, 1
  ensure
    browser&.execute_cdp("Emulation.clearDeviceMetricsOverride")
  end

  test "finance can cancel or deny a request and read the reason on its details page" do
    record = users(:sam).reimbursement_requests.create!(campground: campgrounds(:hidden_valley),
      arrival_date: "2026-07-01", checkout_date: "2026-07-03", fees_paid: "45.25")
    users(:alex).roles = [ roles(:platform_admin) ]
    log_in_as(users(:alex))
    visit edit_admin_reimbursement_request_path(record, status: "all")
    click_button "Deny Reimbursement"
    within "dialog[open]" do
      assert_text "The requester will see exactly what you write."
      assert_selector "textarea[required][aria-describedby='denial-visibility']"
      click_button "Cancel"
    end
    assert_no_selector "dialog[open]"
    assert record.reload.pending?
    click_button "Deny Reimbursement"
    within "dialog[open]" do
      fill_in "Denial reason", with: "Duplicate of reservation #42"
      click_button "Confirm Denial"
    end
    assert_current_path admin_reimbursement_requests_path(status: "all")
    within "#reimbursement_request_#{record.id}" do
      assert_text /denied/i
      assert_no_button "Show Denial Reason"
      click_link "View details", exact: true
    end
    assert_text users(:alex).full_name
    assert_text PacificTime.date(record.reload.denied_at).to_fs(:long)
    assert_text "Duplicate of reservation #42"
    assert_no_button "Deny Reimbursement"
    assert_no_button "Record manual reimbursement"
  end

  test "requesters see only their denial reason without admin details" do
    attributes = { campground: campgrounds(:hidden_valley), arrival_date: "2026-07-01", checkout_date: "2026-07-03",
      fees_paid: "45.25", status: "denied", denied_by: users(:alex), denied_at: Time.utc(2026, 12, 12, 2) }
    users(:sam).reimbursement_requests.create!(attributes.merge(denial_reason: "Duplicate reservation"))
    users(:alex).reimbursement_requests.create!(attributes.merge(denial_reason: "Another member's reason"))
    log_in_as(users(:sam))
    visit reimbursements_path
    assert_no_text :all, "Another member's reason"
    [ 1440, 760, 360, 320 ].each do |width|
      mobile = width <= 760
      page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: width, height: 900, deviceScaleFactor: 1, mobile: mobile)
      trigger = find_button("Reason", exact: true)
      assert_operator trigger.native.rect.width, :<, 100
      if mobile
        assert_operator trigger.native.rect.height, :>=, 44
        trigger.click
      else
        assert_operator trigger.native.rect.height, :<=, 36
        trigger.send_keys(:enter)
      end
      within "dialog[open]" do
        assert_text "Duplicate reservation"
        assert_text "Denied on"
        assert_text "December 11, 2026"
        assert_no_text users(:alex).full_name
        assert_no_text "Denied by"
        assert_selector "button:focus", text: "Close"
        mobile ? click_button("Close") : find_button("Close").send_keys(:escape)
      end
      assert_no_selector "dialog[open]"
      assert_selector "button:focus", exact_text: "Reason"
    end
  ensure
    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
  end

  test "finance can open and cancel the final club expense payout review directly without saving or sending" do
    member = users(:sam)
    member.create_payout_destination!(wallet: "paypal", identifier: "wallet@example.com", confirmed_at: Time.current)
    expense = member.reimbursement_requests.create!(request_type: "club_expense", expense_date: "2026-07-02",
      description: "Club dinner", paid_to: "Summit Market", fees_paid: "35.40")
    log_in_as(assign_role(users(:alex), :finance_admin))
    with_paypal_env(PAYPAL_PAYOUTS_ENABLED: "false") do
      visit admin_reimbursement_requests_path
      click_link "View details to pay or record reimbursement"
      assert_button "Automated payouts are unavailable.", disabled: true
    end
    assert_no_link "Review & Send Reimbursement"
    assert_no_button "Review & Send Reimbursement", disabled: :all
    assert_no_difference "CampsiteReimbursementAttempt.count" do
      with_paypal_env do
        visit admin_reimbursement_requests_path
        click_link "View details to pay or record reimbursement"
        assert_link "Review & Send Reimbursement"
        assert_no_selector ".disabled-tooltip"
        assert_responsive_page
        find_link("Review & Send Reimbursement").send_keys(:enter)
        assert_selector "h2", text: "Confirm reimbursement"
        assert_text "Club dinner"
        assert_text member.full_name
        assert_text "wallet@example.com"
        assert_button "Send $35.40"
        assert_responsive_page
        click_link "Cancel"
        assert_link "View details"
      end
    end
    assert expense.reload.pending?
    assert_empty expense.field_confirmations
  ensure
    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
  end

  test "only confirmed reservations enter finance pending and All keeps exceptions accessible" do
    record = users(:sam).reimbursement_requests.create!(campground: campgrounds(:hidden_valley),
      arrival_date: "2026-07-01", checkout_date: "2026-07-03", fees_paid: "45.25")
    users(:alex).roles = [ roles(:platform_admin) ]
    log_in_as(users(:alex))
    visit admin_trips_path
    find(".admin-nav summary", text: "Trips").click
    click_link "Campsite Review"
    assert_current_path admin_campsite_reviews_path
    assert_text "0 of 7 confirmed"
    assert_no_button "Record manual reimbursement"
    visit admin_reimbursement_requests_path
    assert_text "No pending reimbursement requests"
    select "All", from: "Status"
    assert_text "Awaiting campsite review"
    assert_no_button "Review & Send Reimbursement", disabled: :all
    assert_no_link "Review & Send Reimbursement"
    click_link "View details"
    assert_button "Deny Reimbursement"
    assert_no_button "Record manual reimbursement"
    assert_no_selector ".confirmation-row"
    assert_text "$45.25"
    assert record.reload.pending?
  end

  test "confirmation actions fit their buttons and align across screen sizes" do
    record = users(:sam).reimbursement_requests.create!(campground: campgrounds(:hidden_valley),
      arrival_date: "2026-07-01", checkout_date: "2026-07-03", fees_paid: "144.00",
      field_confirmations: ReimbursementRequest::REVIEW_FIELDS.index_with { users(:alex).id })
    users(:alex).roles = [ roles(:platform_admin) ]
    log_in_as(users(:alex))
    visit admin_campsite_reviews_path
    [ 1440, 1024, 360 ].each do |width|
      page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: width, height: 900, deviceScaleFactor: 1, mobile: false)
      within "#reimbursement_request_#{record.id}" do
        buttons = all(".confirmation-actions a.button", count: 2)
        assert_equal 1, buttons.map { |button| button.native.rect.width }.uniq.size
        buttons.each do |button|
          assert button.evaluate_script("this.scrollWidth <= this.clientWidth && this.scrollHeight <= this.clientHeight")
        end
      end
      assert_operator page.evaluate_script("document.documentElement.scrollWidth - innerWidth"), :<=, 0
    end
  ensure
    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
  end

  test "only the final pending check offers the finance handoff and it fits at every width" do
    users(:alex).roles = [ roles(:trip_admin) ]
    record = users(:sam).reimbursement_requests.create!(campground: campgrounds(:hidden_valley),
      arrival_date: "2026-07-01", checkout_date: "2026-07-03", fees_paid: "45.25")
    log_in_as(users(:alex))
    visit edit_admin_campsite_review_path(record)
    action = "Save and send to finance for reimbursement"
    assert_button "Save progress", exact: true
    all(".confirmation-row input[type=checkbox]", count: 7).first(6).each(&:check)
    assert_button "Save progress", exact: true
    check "confirm_fees_paid"
    assert_button action, exact: true
    uncheck "confirm_user"
    assert_button "Save progress", exact: true
    assert_no_button action
    check "confirm_user"
    [ 1440, 981, 761, 760, 360, 320 ].each do |width|
      page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: width, height: 900, deviceScaleFactor: 1, mobile: width <= 760)
      button = find_button(action, exact: true)
      page.scroll_to(button, align: :center)
      assert button.evaluate_script("this.scrollWidth <= this.clientWidth && this.scrollHeight <= this.clientHeight && this.offsetHeight >= 44")
      assert page.evaluate_script("document.documentElement.scrollWidth <= innerWidth")
      assert_link "Cancel"
    end
    assert_no_difference "CampsiteReimbursementAttempt.count" do
      find_button(action, exact: true).send_keys(:enter)
      assert_text "The request is ready for reimbursement in Finance."
    end
    assert record.reload.confirmed?
    assert record.pending?
    assert_nil record.campsite
    visit edit_admin_campsite_review_path(record)
    assert_button "Save changes", exact: true
    assert_no_button action
    record.paid!
    visit edit_admin_campsite_review_path(record)
    assert_button "Save changes", exact: true
    assert_no_button action, exact: true
    uncheck "confirm_fees_paid"
    check "confirm_fees_paid"
    assert_button "Save changes", exact: true
  ensure
    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
  end

  test "matching trip selection is separated from attached receipts" do
    trip = trips(:yosemite)
    record = users(:sam).reimbursement_requests.create!(campground: campgrounds(:hidden_valley),
      arrival_date: trip.start_date, checkout_date: trip.end_date, fees_paid: "45.25",
      field_confirmations: ReimbursementRequest::REVIEW_FIELDS.index_with { users(:alex).id })
    record.receipts.attach(io: File.open(Rails.root.join("public/icon.png")), filename: "sample.png")
    log_in_as assign_role(users(:alex), :trip_admin)
    visit new_admin_reimbursement_request_campsite_path(record)
    assert_link "Receipt 1"
    assert_select "Camping trip"
    [ 1440, 760, 360, 320 ].each do |width|
      page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: width, height: 900, deviceScaleFactor: 1, mobile: width <= 760)
      receipts = find(".trip-assignment-receipts").native.rect
      label = find("label", text: "Camping trip").native.rect
      assert_in_delta 28, label.y - receipts.y - receipts.height, 1
      assert page.evaluate_script("document.documentElement.scrollWidth <= innerWidth")
    end
  ensure
    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
  end

  test "admin adds a requested campsite to a published trip on mobile" do
    trip = trips(:yosemite)
    record = users(:sam).reimbursement_requests.create!(campground: campgrounds(:hidden_valley),
      arrival_date: trip.start_date, checkout_date: trip.end_date, fees_paid: "45.25")
    users(:alex).roles = [ roles(:platform_admin) ]
    log_in_as(users(:alex))
    page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: 360, height: 900, deviceScaleFactor: 1, mobile: false)
    visit admin_campsite_reviews_path
    assert_no_link "Add to trip"
    click_link "Confirm Campsite Details"
    assert_text "Sam Lee"
    assert_text "No receipt attached"
    assert_operator page.evaluate_script("document.documentElement.scrollWidth - innerWidth"), :<=, 0
    all(".confirmation-row input[type=checkbox]", count: 7).each do |field|
      field.check
      assert_no_selector ".confirmation-row input[type=checkbox]:disabled"
    end
    assert_text "7 of 7 checked"
    assert_empty record.reload.field_confirmations
    assert_no_link "Back to requests"
    click_button "Save and send to finance for reimbursement", exact: true
    assert_text "The request is ready for reimbursement in Finance."
    assert_link "Add to trip"
    assert_link "View details"
    assert_no_link "Confirm Campsite Details"
    assert_no_text "All fields confirmed"
    click_link "Add to trip"
    select trip.name, from: "Camping trip"
    fill_in "Campsite #", with: "B5"
    fill_in "Participant capacity", with: "6"
    fill_in "Car capacity", with: "2"
    click_button "Add campsite"
    assert_selector ".admin-campsite-card", text: "B5"
    assert_selector "#admin-campsite-#{record.reload.campsite_id}", text: "B5"
    with_paypal_env do
      visit admin_reimbursement_requests_path
      click_link "View details to pay or record reimbursement"
      assert_text "A confirmed reimbursement account is required for automated payouts."
    end
    assert_no_link "View campsite"
    assert_no_link "Add to trip"
  ensure
    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
  end

  test "editing preserves saved and newly checked confirmations" do
    record = users(:sam).reimbursement_requests.create!(campground: campgrounds(:hidden_valley),
      campsite_number: "065", registration_number: "R-1", arrival_date: "2026-07-01", checkout_date: "2026-07-03",
      fees_paid: "144.00", field_confirmations: { "campground" => users(:alex).id, "location" => users(:alex).id })
    record.receipts.attach(io: File.open(Rails.root.join("public/icon.png")), filename: "receipt.png", content_type: "image/png")
    users(:alex).roles = [ roles(:platform_admin) ]
    log_in_as(users(:alex))
    visit edit_admin_campsite_review_path(record)
    assert_selector ".confirmation-row .currency-field span", text: "$"
    assert_text "1 of 7 confirmed"
    assert_field "Fees paid", with: "144.00"
    fill_in "Fees paid", with: "125.5"
    select "Upper Pines — Yosemite National Park", from: "Campground"
    assert_field "Fees paid", with: "125.50"
    assert_checked_field "confirm_campground"
    assert_no_selector "#confirm_location", visible: :all
    fill_in "Campsite #", with: "066"
    check "confirm_campsite_number"
    assert_not record.reload.field_confirmations.key?("campsite_number")
    fill_in "Campsite #", with: "067"
    assert_checked_field "confirm_campsite_number"
    click_button "Save progress", exact: true
    assert_text "Campsite review saved"
    assert_equal campgrounds(:upper_pines), record.reload.campground
    assert_equal "067", record.campsite_number
    assert_equal %w[campground campsite_number], record.field_confirmations.keys.sort
  end

  test "finance club expense previews allow three lines and keep the full description in details" do
    records = create_expense_previews(users(:sam))
    description = records.first.description
    log_in_as(assign_role(users(:alex), :finance_admin))
    [ 1440, 760, 360 ].each do |width|
      page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: width, height: 900, deviceScaleFactor: 1, mobile: width <= 760)
      visit admin_reimbursement_requests_path
      [ find(".club-expense-summary > strong", exact_text: "Firewood"), find(".club-expense-summary > div", exact_text: "Snacks") ].each do |text|
        assert text.evaluate_script("this.scrollHeight === this.clientHeight")
      end
      records.each do |record|
        within "#reimbursement_request_#{record.id}" do
          preview = find(".club-expense-summary > :last-child", exact_text: description)
          assert_preview_lines(preview, limit: 3, expect_overflow: width != 760)
          click_link "View details"
        end
        full = find(".reimbursement-details dd", exact_text: "Cragmont Climbing: #{description}")
        assert full.evaluate_script("this.scrollHeight === this.clientHeight")
        click_link "Back to requests"
      end
    end
  ensure
    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
  end

  test "mixed finance rows keep short dates on one line and put the campsite number beneath the campground" do
    member = users(:sam)
    common = { created_at: Time.utc(2026, 12, 31, 6), fees_paid: "35.40" }
    member.reimbursement_requests.create!(**common, request_type: "club_expense", expense_date: "2026-07-04",
      description: "Food and supplies for the annual club gathering. " * 5, paid_to: "Summit Market")
    member.reimbursement_requests.create!(**common, campground: campgrounds(:hidden_valley), campsite_number: "007A",
      arrival_date: "2026-11-20", checkout_date: "2026-11-22")
    no_payee = member.reimbursement_requests.create!(request_type: "club_expense", expense_date: "2026-07-04",
      description: "Firewood", fees_paid: "12.25")
    log_in_as(assign_role(users(:alex), :finance_admin))
    visit admin_reimbursement_requests_path(status: "all")
    assert_no_selector "th", exact_text: "TYPE", visible: :all
    assert_no_selector "td[data-label=Type]", visible: :all
    assert_selector ".reimbursement-requests thead th", count: 7, visible: :all
    assert_selector "td[data-label=Submitted] time", text: "12/30/26", count: 2
    assert_selector "td[data-label='Expense date'] time", text: "7/4/26", count: 2
    assert_selector "td[data-label=Reservation] time", exact_text: "Arrival: 11/20/26"
    assert_selector "td.expense-description strong", exact_text: "Summit Market"
    assert_selector "td.expense-description strong + div", exact_text: ("Food and supplies for the annual club gathering. " * 5).strip
    within "#reimbursement_request_#{no_payee.id}" do
      assert_selector "td.expense-description", exact_text: "Firewood"
      assert_selector "td.expense-description strong", exact_text: "Firewood"
      assert_no_selector "td.expense-description strong + *"
    end
    assert_no_text "Joshua Tree National Park"
    [ 1440, 1024, 981, 820, 390, 360, 320 ].each do |width|
      page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: width, height: 900, deviceScaleFactor: 1, mobile: width <= 760)
      assert_selector ".reimbursement-requests tbody tr > td:nth-child(3)[data-label=Details]", count: 2
      assert_selector ".reimbursement-requests tbody tr > td:nth-child(3)[data-label=Campground]"
      assert_selector ".reimbursement-requests tbody tr > td:nth-child(7).confirmation-actions", count: 3
      name = find("td[data-label=Campground] strong", text: "Hidden Valley")
      number = find("td[data-label=Campground] strong + div", exact_text: "Campsite #007A")
      assert_operator name.evaluate_script("parseInt(getComputedStyle(this).fontWeight)"), :>=, 600
      assert_operator number.native.rect.y, :>, name.native.rect.y
      assert page.evaluate_script("document.documentElement.scrollWidth <= innerWidth"), "Page overflow at #{width}px"
      assert page.evaluate_script(<<~JS), "Date wrapped or clipped at #{width}px"
        [...document.querySelectorAll(".reimbursement-requests time")].every(time => {
          const cell = time.closest("td").getBoundingClientRect()
          const range = document.createRange()
          range.selectNodeContents(time)
          const boxes = range.getClientRects()
          return boxes.length === 1 && boxes[0].left >= cell.left - 1 && boxes[0].right <= Math.min(innerWidth, cell.right) + 1
        })
      JS
    end
    within("#reimbursement_request_#{no_payee.id}") { click_link "View details" }
    assert_selector ".reimbursement-details dd", text: "Not provided"
    assert_selector ".reimbursement-details dd", text: "No receipt attached."
    assert_button "Deny Reimbursement"
    assert_no_button "Save"
    [ 320, 1366 ].each do |width|
      page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: width, height: 900, deviceScaleFactor: 1, mobile: width <= 760)
      assert page.evaluate_script("document.documentElement.scrollWidth <= innerWidth")
    end
    click_button "Deny Reimbursement"
    within "dialog[open]" do
      fill_in "Denial reason", with: "Duplicate expense"
      click_button "Confirm Denial"
    end
    assert_text "Reimbursement denied."
    assert no_payee.reload.denied?
    assert_equal "Firewood", no_payee.description
  ensure
    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
  end

  test "finance can filter requests and open member receipts on desktop and mobile" do
    record = users(:sam).reimbursement_requests.create!(campground: campgrounds(:hidden_valley), campsite_number: "B12", registration_number: "00023-A",
      arrival_date: "2026-07-01", checkout_date: "2026-07-03", fees_paid: "45.25")
    tall_receipt = Vips::Image.black(500, 1800).write_to_buffer(".png")
    record.receipts.attach(io: StringIO.new(tall_receipt), filename: "receipt.png", content_type: "image/png")
    record.receipts.attach(io: StringIO.new(tall_receipt), filename: "second.png", content_type: "image/png")
    users(:alex).roles = [ roles(:platform_admin) ]
    log_in_as(users(:alex))
    visit admin_trips_path
    find(".admin-nav-toggle").click unless has_selector?(".admin-nav", wait: 0)
    find(".admin-nav summary", text: "Finances").send_keys(:return)
    click_link "Reimbursement Requests"
    [ 1440, 360 ].each do |width|
      page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: width, height: 900, deviceScaleFactor: 1, mobile: false)
      width == 360 ? click_link("Denied") : select("Denied", from: "Status")
      assert_text "No denied reimbursement requests."
      width == 360 ? click_link("All") : select("All", from: "Status")
      assert_text "Sam Lee"
      assert_selector "td[data-label='Campground']", exact_text: "Hidden Valley Campsite #B12", normalize_ws: true
      assert_selector "td[data-label='Reservation']", text: "Arrival: 7/1/26"
      assert_text(width == 360 ? "$49.50" : "$45.25")
      assert_operator page.evaluate_script("document.documentElement.scrollWidth - innerWidth"), :<=, 0
      assert_no_link "Receipt 1"
      click_link "View details"
      assert_selector ".reimbursement-details dd", text: "00023-A"
      assert_finance_reservation_order(width)
      assert_selector ".confirmation-preview img[alt^='Receipt 1']"
      click_button "Receipt 2"
      assert_selector ".confirmation-preview img[alt^='Receipt 2']"
      assert_no_selector ".confirmation-row"
      assert_button "Deny Reimbursement"
      assert page.evaluate_script("document.documentElement.scrollWidth <= innerWidth")
      visit admin_campsite_reviews_path
      click_link "Confirm Campsite Details"
      assert_field "Checkout", with: "2026-07-03"
      assert_field "Registration #", with: "00023-A"
      assert_text "Compare each field"
      assert_selector ".confirmation-receipts + .confirmation-admins", text: "Fields last confirmed by:"
      assert_operator find(".confirmation-admins").native.rect.y, :>, find(".confirmation-preview").evaluate_script("this.getBoundingClientRect().bottom + scrollY")
      assert_selector ".confirmation-preview img[alt^='Receipt 1']"
      click_button "Receipt 2"
      assert_selector ".confirmation-preview img[alt^='Receipt 2']"
      assert_operator page.evaluate_script("document.documentElement.scrollWidth - innerWidth"), :<=, 0
      check "confirm_fees_paid"
      fill_in "Fees paid", with: width == 360 ? "45.25" : "49.50"
      assert_checked_field "confirm_fees_paid"
      check "confirm_user"
      assert_text "2 of 7 checked · Unsaved changes"
      assert_empty record.reload.field_confirmations
      click_button "Save progress", exact: true
      assert_text "2 of 7 confirmed"
      if width == 360
        assert_selector ".request-status-links a[aria-current=page]", text: "All"
      else
        assert_equal "all", find_field("Status").value
      end
      click_link "Confirm Campsite Details"
      assert_checked_field "confirm_fees_paid"
      assert_checked_field "confirm_user"
      uncheck "confirm_user"
      fill_in "Fees paid", with: "99.99"
      click_link "Cancel"
      assert_text "2 of 7 confirmed"
      assert_text(width == 360 ? "$45.25" : "$49.50")
      click_link "Confirm Campsite Details"
      uncheck "confirm_user"
      uncheck "confirm_fees_paid"
      click_button "Save progress", exact: true
      assert_text "0 of 7 confirmed"
      visit admin_reimbursement_requests_path
    end
  ensure
    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
  end

  test "checkout opens in the arrival month and preserves a selected checkout" do
    log_in_as(users(:sam))
    visit new_reimbursement_path(request_type: "campsite_registration")
    arrival = Date.current.next_year.end_of_month
    fill_in "Arrival Date", with: arrival
    assert_field "Checkout Date", with: ""

    checkout = find_field("Checkout Date")
    checkout.click
    assert_field "Checkout Date", with: arrival.iso8601
    checkout.send_keys(:escape, :tab)

    fill_in "Checkout Date", with: arrival.tomorrow
    checkout.click
    assert_field "Checkout Date", with: arrival.tomorrow.iso8601
  end

  test "submitting a Yosemite request saves the receipt images and returns to Reimbursements" do
    log_in_as(users(:sam))
    visit new_reimbursement_path(request_type: "campsite_registration")
    select "Upper Pines — Yosemite National Park", from: "Campground"
    fill_in "Arrival Date", with: Date.new(2026, 7, 1)
    fill_in "Checkout Date", with: Date.new(2026, 7, 3)
    fill_in "Campsite #", with: "007A"
    fill_in "Registration #", with: "000123-ABC"
    assert_selector ".currency-field span", text: "$"
    assert_selector ".currency-field span + input#reimbursement_request_fees_paid"
    fill_in "Fees Paid", with: "84.25"
    attach_file "Confirmation receipts", [ Rails.root.join("public/icon.png"),
      Rails.root.join("app/assets/images/trip-reports/2026-08-14-tuolumne.jpg") ].map(&:to_s)
    click_button "Submit request"
    assert_current_path reimbursements_path
    assert_text "Your campsite reimbursement request was submitted."
    record = users(:sam).reimbursement_requests.sole
    assert_equal "000123-ABC", record.registration_number
    assert_equal Date.new(2026, 7, 1), record.arrival_date
    assert_equal 2, record.receipts.count
    assert_no_link "My Reimbursement Requests"
    assert_link "Add reimbursement account"
    assert_selector "h2", exact_text: "Pending"
    assert_text "Upper Pines"
    assert_text "Campsite #007A"
    assert_no_text "Yosemite National Park"
    assert_no_text "000123-ABC"
    assert_no_text "Registration #"
    assert_text "Arrival · 7/1/26"
    assert_text "Checkout · 7/3/26"
    assert_text "$84.25"
    click_link "Image 1"
    within "dialog[open]" do
      assert_selector "h2", text: "Image 1"
      assert_selector "img[alt='Image 1 for Upper Pines']" do |img|
        img.evaluate_script("this.naturalWidth > 0")
      end
      click_button "Close"
    end
    assert_no_selector "dialog[open]"
    assert_current_path reimbursements_path
    page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: 360, height: 900, deviceScaleFactor: 1, mobile: false)
    assert_operator page.evaluate_script("document.documentElement.scrollWidth - innerWidth"), :<=, 0
    assert_selector "td[data-label=Expense]", exact_text: "Upper Pines Campsite #007A", normalize_ws: true
    assert_selector "td[data-label=Date]", exact_text: "Arrival · 7/1/26 Checkout · 7/3/26", normalize_ws: true
    assert_link "Upper Pines", href: reimbursement_path(record)
    assert_no_link "Edit"
    click_link "Image 2"
    assert_selector "dialog[open] img[alt='Image 2 for Upper Pines']" do |img|
      img.evaluate_script("this.naturalWidth > 0 && this.getBoundingClientRect().right <= innerWidth")
    end
    find("dialog[open] button", text: "Close").send_keys(:escape)
    assert_no_selector "dialog[open]"
    assert_current_path reimbursements_path
    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
    assert_equal File.binread(Rails.root.join("public/icon.png")), record.receipts.find { |image| image.content_type == "image/png" }.download
  end

  test "Recreation.gov requirements update when switching campgrounds and on member edits" do
    flagged = Campground.create!(name: "Pine Ridge", location: "California", recreation_gov: true)
    campgrounds(:upper_pines).update!(recreation_gov: false)
    member = users(:sam)
    log_in_as(member)
    visit new_reimbursement_path(request_type: "campsite_registration")
    select "Pine Ridge — California", from: "Campground"
    assert_selector "form .required-marker", count: 7
    assert_selector "input[data-reimbursement-target=conditional][required]", count: 2
    assert_selector "input[type=file][required]"
    select "Upper Pines — Yosemite National Park", from: "Campground"
    assert_selector "form .required-marker", count: 4
    assert_no_selector "input[data-reimbursement-target=conditional][required], input[type=file][required]"
    fill_in "Arrival Date", with: Date.new(2026, 7, 1)
    fill_in "Checkout Date", with: Date.new(2026, 7, 3)
    fill_in "Fees Paid", with: "23"
    select "Pine Ridge — California", from: "Campground"
    fill_in "Registration #", with: "R55"
    fill_in "Campsite #", with: "   "
    attach_file "Confirmation receipts", Rails.root.join("public/icon.png").to_s
    click_button "Submit request"
    assert_selector ".form-errors", text: /Campsite number/
    assert_selector "form .required-marker", count: 7
    assert_selector "input[type=file][required]"
    assert_equal [ "icon.png" ], selected_receipts
    fill_in "Campsite #", with: "55"
    click_button "Submit request"
    assert_current_path reimbursements_path
    assert_equal flagged, member.reimbursement_requests.sole.campground
    assert_equal "icon.png", member.reimbursement_requests.sole.receipts_attachments.sole.filename.to_s
    click_link "Pine Ridge"
    click_link "Edit"
    assert_selector "input[data-reimbursement-target=conditional][required]", count: 2
    assert_selector "input[type=file]:not([required])"
    check "Remove receipt 1"
    assert_selector "input[type=file][required]"
    select "Upper Pines — Yosemite National Park", from: "Campground"
    assert_selector "form .required-marker", count: 4
    assert_selector "input[type=file]:not([required])"
  end

  test "the selected campground controls required fields on mobile and desktop" do
    log_in_as(users(:sam))
    [ 360, 1440 ].each do |width|
      page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: width, height: 900, deviceScaleFactor: 1, mobile: false)
      visit reimbursements_path
      click_link "Campsite registration"
      assert_selector "h1", exact_text: "Request Campsite Reimbursement"
      blocks = all("#receipt-help > p", count: 3).to_a
      assert_equal "At least one confirmation receipt is required for Recreation.gov campgrounds.", blocks.first.text
      details = blocks.second.find("strong", exact_text: "campground, dates, registration number, and fees paid")
      assert_operator details.evaluate_script("Number(getComputedStyle(this).fontWeight)"), :>=, 700
      assert_equal "400", blocks.second.evaluate_script("getComputedStyle(this).fontWeight")
      assert_in_delta find("#receipt-help").native.rect.y, blocks.first.native.rect.y, 1
      blocks.each_cons(2) do |first, second|
        assert_in_delta 8, second.native.rect.y - first.native.rect.y - first.native.rect.height, 1
      end
      blocks.each do |block|
        assert block.evaluate_script("this.scrollWidth <= this.clientWidth && this.getBoundingClientRect().right <= innerWidth")
      end
      assert_selector "form .required-marker", count: 4
      select "Upper Pines — Yosemite National Park", from: "Campground"
      assert_selector "form .required-marker", count: 7
      assert_selector "input[type=file][multiple][required]"
      assert_selector "input[type=text][required]", count: 2
      assert_operator page.evaluate_script("document.documentElement.scrollWidth - innerWidth"), :<=, 0
      select "Hidden Valley — Joshua Tree National Park", from: "Campground"
      assert_no_selector "input[type=file][required], input[type=text][required]"
      assert_selector "form .required-marker", count: 4
      click_link "Cancel"
      assert_current_path reimbursements_path
    end
  ensure
    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
  end

  test "Club campsite review gives receipts more desktop space and stacks the complete form on smaller screens" do
    record = users(:sam).reimbursement_requests.create!(campground: campgrounds(:hidden_valley), campsite_number: "22",
      arrival_date: "2026-07-01", checkout_date: "2026-07-03", registration_number: "R-204", fees_paid: "55.25")
    record.receipts.attach(io: File.open(Rails.root.join("public/icon.png")), filename: "confirmation.png")
    pdf = Prawn::Document.new { |doc| doc.text "Synthetic receipt" }
    record.receipts.attach(io: StringIO.new(pdf.render), filename: "cost.pdf", content_type: "application/pdf")
    log_in_as(assign_role(users(:alex), :trip_admin))
    visit edit_admin_campsite_review_path(record)
    all(".confirmation-row input[type=checkbox]", count: 7).each(&:check)
    action = find_button("Save and send to finance for reimbursement", exact: true)
    layout = find(".campsite-review-layout")
    preview = find(".confirmation-preview")
    form = layout.find(".admin-form")
    assert_button "Receipt 1"
    assert_link "Receipt 2 (PDF)", href: receipt_admin_campsite_review_path(record, record.receipts_attachments.last)
    [ 1440, 1280, 1100, 1024, 981, 980, 820, 760, 360, 320 ].each do |width|
      page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: width, height: 900, deviceScaleFactor: 1, mobile: width <= 760)
      assert page.evaluate_script("document.documentElement.scrollWidth <= innerWidth"), "Overflow at #{width}px"
      assert layout.evaluate_script("this.scrollWidth <= this.clientWidth + 1")
      assert form.evaluate_script("this.scrollWidth <= this.clientWidth + 1")
      assert action.evaluate_script("this.scrollWidth <= this.clientWidth && this.scrollHeight <= this.clientHeight")
      if width > 980
        assert_in_delta 0.72, preview.native.rect.width.fdiv(layout.native.rect.width), 0.04
        assert_operator form.native.rect.x, :>, preview.native.rect.x + preview.native.rect.width
      else
        assert_operator form.native.rect.y, :>, preview.native.rect.y + preview.native.rect.height
        assert_in_delta layout.native.rect.width, preview.native.rect.width, 1
      end
    end
    assert_field "Registration #", with: "R-204"
    click_link "Cancel"
    assert_current_path admin_campsite_reviews_path
    assert_empty record.reload.confirmed_fields
  ensure
    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
  end

  test "disabled automated payouts sit after denial on Finance details and wrap safely on phones" do
    requester = users(:sam)
    log_in_as(assign_role(users(:alex), :finance_admin))
    reservation = requester.reimbursement_requests.create!(campground: campgrounds(:hidden_valley), campsite_number: "45",
      arrival_date: "2026-07-01", checkout_date: "2026-07-03", fees_paid: "45.25",
      field_confirmations: ReimbursementRequest::REVIEW_FIELDS.index_with { users(:alex).id })
    expense = requester.reimbursement_requests.create!(request_type: "club_expense", expense_date: "2026-06-30",
      description: "Club dinner", fees_paid: "35.40")
    with_paypal_env(PAYPAL_PAYOUTS_ENABLED: "false") do
      [ reservation, expense ].each do |record|
        visit edit_admin_reimbursement_request_path(record)
        assert_no_link "Review & Send Reimbursement"
        assert_no_text "No money will be sent."
        assert_no_text "Record the payment here afterward"
        unavailable = find_button("Automated payouts are unavailable.", disabled: true)
        assert_equal "button", unavailable[:type]
        assert_equal "not-allowed", unavailable.evaluate_script("getComputedStyle(this).cursor")
        assert_equal "rgb(231, 235, 232)", unavailable.evaluate_script("getComputedStyle(this).backgroundColor")
        deny = find_button("Deny Reimbursement")
        manual = find_button("Record manual reimbursement")
        [ 1440, 1024, 760, 360, 320 ].each do |width|
          page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: width, height: 900, deviceScaleFactor: 1, mobile: width <= 760)
          assert page.evaluate_script("document.documentElement.scrollWidth <= innerWidth")
          assert unavailable.evaluate_script("this.scrollWidth <= this.clientWidth && this.scrollHeight <= this.clientHeight")
          assert_in_delta 48, deny.native.rect.y - (manual.native.rect.y + manual.native.rect.height), 1
          if record.club_expense?
            assert_in_delta deny.native.rect.width, unavailable.native.rect.width, 1
            assert deny.evaluate_script("this.scrollWidth <= this.clientWidth && this.scrollHeight <= this.clientHeight")
            if width >= 760
              assert_in_delta deny.native.rect.height, unavailable.native.rect.height, 1
              assert_in_delta deny.native.rect.y, unavailable.native.rect.y, 1
            end
          end
          if width == 1440
            assert_operator unavailable.native.rect.x, :>, deny.native.rect.x + deny.native.rect.width
            assert_in_delta deny.native.rect.y, unavailable.native.rect.y, 1
          elsif width <= 360
            assert_operator unavailable.native.rect.y, :>, deny.native.rect.y + deny.native.rect.height
          end
        end
        assert record.reload.pending?
        assert_nil record.campsite_reimbursement
      end
    end
  ensure
    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
  end

  test "Finance shows attribution under the status and mixed campsite receipts below both panels" do
    record = users(:sam).reimbursement_requests.create!(campground: campgrounds(:hidden_valley), campsite_number: "22",
      arrival_date: "2026-07-01", checkout_date: "2026-07-03", fees_paid: "55.25",
      field_confirmations: ReimbursementRequest::REVIEW_FIELDS.index_with { users(:alex).id }, last_confirmed_by: users(:alex))
    record.receipts.attach(io: File.open(Rails.root.join("public/icon.png")), filename: "campsite.png")
    pdf = Prawn::Document.new { |doc| doc.text "Synthetic campsite receipt" }
    record.receipts.attach(io: StringIO.new(pdf.render), filename: "campsite.pdf", content_type: "application/pdf")
    log_in_as(assign_role(users(:alex), :finance_admin))
    visit admin_reimbursement_requests_path
    click_link "View details to pay or record reimbursement"
    assert_button "Record manual reimbursement"
    assert_selector ".finance-request-status + .finance-attribution dt", text: "Confirmed by"
    assert_selector ".finance-attribution dd", text: users(:alex).full_name
    assert_selector ".finance-attribution + .finance-attribution dt", text: "Added to Trip by"
    assert_selector ".finance-attribution + .finance-attribution dd", text: "Not yet added"
    assert_selector ".finance-reservation-receipts .confirmation-preview img[alt^='Receipt 1']"
    assert_selector ".finance-reservation-receipts iframe[title='Receipt 2 (PDF)']"
    assert_link "Open PDF", href: receipt_admin_reimbursement_request_path(record, record.receipts_attachments.last)
    [ 1440, 981, 820, 761, 760, 360, 320 ].each do |width|
      page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: width, height: 900, deviceScaleFactor: 1, mobile: width <= 760)
      assert_finance_reservation_order(width)
    end
  ensure
    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
  end

  private

  def assert_finance_reservation_order(width)
    details = find(".finance-reservation h3", exact_text: "Request details").native.rect
    payment = find(".finance-reservation h3", exact_text: "Reimbursement").native.rect
    receipts = find(".finance-reservation + .finance-reservation-receipts").native.rect
    assert_selector ".finance-reservation-receipts:last-child"
    assert_selector ".finance-attribution dt", text: "Added to Trip by", count: 1
    assert_selector ".finance-attribution dd", text: "Not yet added", count: 1
    assert_no_selector ".finance-attribution a"
    assert_no_selector ".confirmation-admins"
    if width > 760
      assert_operator details.x, :<, payment.x
      assert_in_delta details.y, payment.y, 1
    else
      assert_operator details.y, :<, payment.y
    end
    assert_operator receipts.y, :>, find(".finance-payment").evaluate_script("this.getBoundingClientRect().bottom + scrollY") - 1
    assert_operator receipts.y, :>, find(".finance-reservation").evaluate_script("this.getBoundingClientRect().bottom + scrollY") - 1
    assert page.evaluate_script("document.documentElement.scrollWidth <= innerWidth")
  end

  def create_expense_previews(member)
    fields = { request_type: "club_expense", expense_date: "2026-07-04", fees_paid: "29.05" }
    description = ("Food and supplies for a weekend of group climbing. " * 4) + "End of full description."
    member.reimbursement_requests.create!(**fields, description: "Firewood")
    member.reimbursement_requests.create!(**fields, description: "Snacks", paid_to: "Market")
    [ nil, "Summit Store" ].map do |payee|
      member.reimbursement_requests.create!(**fields, description: description, paid_to: payee)
    end
  end

  def assert_preview_lines(text, limit:, expect_overflow:)
    visible, full, line = text.evaluate_script("[this.clientHeight, this.scrollHeight, parseFloat(getComputedStyle(this).lineHeight)]")
    assert_operator full, :>, visible if expect_overflow
    assert_in_delta [ full, limit * line ].min, visible, 1
  end

  def selected_receipts
    find("input[type=file]").evaluate_script("Array.from(this.files, file => file.name)")
  end

  def assert_pdf_tab(path, label:)
    tab = window_opened_by { click_link label, exact: true }
    within_window(tab) do
      assert_current_path path
      assert_equal "application/pdf", page.evaluate_script("document.contentType")
    end
  ensure
    tab&.close
  end

  def assert_account_panels
    [ 1440, 760, 360, 320 ].each do |width|
      page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: width, height: 900, deviceScaleFactor: 1, mobile: width <= 760)
      title, account, history = all("main > .panel", count: 3)
      within(title) { assert_selector ".reimbursement-choices a", count: 3 }
      within(account) { assert_selector "h2", text: "Reimbursement Account" }
      assert_operator title.native.rect.y + title.native.rect.height, :<, account.native.rect.y
      assert_operator account.native.rect.y + account.native.rect.height, :<, history.native.rect.y
      assert page.evaluate_script("document.documentElement.scrollWidth <= innerWidth")
    end
  end

  def assert_responsive_page
    [ 1440, 820, 760, 360, 320 ].each do |width|
      page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: width, height: 900,
        deviceScaleFactor: 1, mobile: width <= 760)
      assert_selector "h1", count: 1, visible: :all
      assert page.evaluate_script("document.documentElement.scrollWidth <= innerWidth"), "#{current_path} overflows at #{width}px"
      all(".reimbursement-account-warning", wait: 0).each do |warning|
        icon = warning.find("svg").native.rect
        message = warning.find("span").native.rect
        assert_operator icon.x + icon.width, :<, message.x
        assert_in_delta icon.y, message.y, 1
        assert_operator message.x + message.width, :<=, width
      end
      all(".reimbursement-choices .button, .admin-form input, .admin-form textarea, .confirmation-actions .button", wait: 0).each do |control|
        assert control.evaluate_script("this.getBoundingClientRect().right <= innerWidth + 1"), "#{current_path} clipped at #{width}px"
      end
    end
  end
end

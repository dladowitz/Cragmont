require "application_system_test_case"

class ReimbursementUploadFailuresTest < ApplicationSystemTestCase
  setup do
    @member = users(:sam)
    log_in_as(@member)
    visit new_reimbursement_path(request_type: "club_expense")
    fill_in "Expense date", with: Date.new(2026, 7, 2)
    fill_in "Amount paid", with: "35.40"
    fill_in "Description", with: "Club dinner"
    @pdf = Tempfile.new([ "dinner", ".pdf" ], binmode: true)
    @pdf.write(Prawn::Document.new { |pdf| pdf.text "Dinner receipt" }.render)
    @pdf.flush
    attach_file "Receipt or documentation", @pdf.path
    assert_selector ".selected-receipts li", count: 1
    assert_button "Submit request", disabled: false
  end

  teardown do
    @pdf&.close!
  end

  test "a missing local file gives a specific recovery and the member can choose a working copy" do
    @pdf.unlink
    assert_no_difference "ReimbursementRequest.count" do
      click_button "Submit request"
      assert_selector ".form-errors:focus", text: "Download a local copy"
      assert_field "Description", with: "Club dinner"
      assert_selector ".selected-receipts li", count: 1
    end
    within(".selected-receipts") { click_button "Remove" }
    assert_no_text "Download a local copy"
    Tempfile.create([ "local-copy", ".pdf" ], binmode: true) do |copy|
      copy.write(Prawn::Document.new { |pdf| pdf.text "Dinner receipt" }.render)
      copy.flush
      attach_file "Receipt or documentation", copy.path
      click_button "Submit request"
      assert_current_path reimbursements_path
      assert_text "On belay! Your club expense was submitted for review."
    end
    assert_equal "application/pdf", @member.reimbursement_requests.sole.receipts_attachments.sole.content_type
  end

  test "the edit dialog checks the PDF on selection and a readable copy is added beside the original JPEG" do
    Dir.mktmpdir do |dir|
      jpeg = File.join(dir, "Club's dinner (1) - v.2.Receipt.jpg")
      pdf = File.join(dir, "Club's dinner (1) - v.2.Receipt.pdf")
      File.binwrite(jpeg, Vips::Image.black(240, 160).write_to_buffer(".jpg"))
      FileUtils.cp(@pdf.path, pdf)
      attach_file "Receipt or documentation", jpeg
      click_button "Submit request"
      assert_current_path reimbursements_path
      record = @member.reimbursement_requests.sole
      original = record.receipts_attachments.sole
      assert_equal "image/jpeg", original.content_type
      click_link "Club dinner"
      within("dialog[open].reimbursement-dialog") do
        click_link "Edit"
        assert_field "Description", with: "Club dinner"
        fill_in "Description", with: "Club supper"
        page.execute_script(<<~JS)
          window.receiptSubmits = 0
          document.addEventListener("turbo:submit-start", () => window.receiptSubmits++)
          const read = FileReader.prototype.readAsArrayBuffer
          FileReader.prototype.readAsArrayBuffer = function() {
            FileReader.prototype.readAsArrayBuffer = read
            throw new DOMException("Unreadable test file", "NotReadableError")
          }
        JS
        attach_file "Receipts (optional)", pdf
        assert_selector "[role=alert]:focus", text: "Your browser couldn’t read selected file 1."
        assert_text "Download a local copy"
        assert_no_text "The connection failed"
        assert_button "Save changes", disabled: true
        assert_field "Description", with: "Club supper"
        assert_unchecked_field "Remove receipt 1"
        assert_equal 0, page.evaluate_script("window.receiptSubmits")
        assert_equal "Club dinner", record.reload.description
        assert_equal original, record.receipts_attachments.sole
        within(".selected-receipts") { click_button "Remove" }
        attach_file "Receipts (optional)", pdf
        assert_no_text "Download a local copy"
        click_button "Save changes"
      end
      assert_current_path reimbursements_path
      assert_text "On belay! Your reimbursement request was saved."
      assert_equal "Club supper", record.reload.description
      saved = record.receipts_attachments
      assert_equal 2, saved.size
      assert_includes saved, original
      added = saved.find { |attachment| attachment.content_type == "application/pdf" }
      assert_equal File.basename(pdf), added.filename.to_s
      assert_equal File.binread(pdf), added.download
    end
  end

  test "a slow read is distinct from a network failure and removing it allows submission without a receipt" do
    page.execute_script("FileReader.prototype.readAsArrayBuffer = function() {}")
    attach_file "Receipt or documentation", Rails.root.join("public/icon.png").to_s
    assert_text "Checking selected files…"
    assert_button "Submit request", disabled: true
    assert_selector "[role=alert]:focus", text: "taking too long to read selected file 1", wait: 5
    assert_no_text "The connection failed"
    assert_empty @member.reimbursement_requests
    within(".selected-receipts") { click_button "Remove" }
    click_button "Submit request"
    assert_current_path reimbursements_path
    assert_not @member.reimbursement_requests.reload.sole.receipts.attached?
  end

  test "an immediate failed fetch keeps a readable PDF and the entry for a deliberate retry" do
    fail_next_upload("throw new TypeError('Failed to fetch')")
    assert_no_difference "ReimbursementRequest.count" do
      click_button "Submit request"
      assert_selector ".form-errors:focus", text: "We couldn’t confirm whether your request was saved."
      assert_selector "a[target=_blank][rel~=noopener][href='/reimbursements']", text: "Check your reimbursement history"
      assert_no_text "Download a local copy"
      assert_button "Submit request", disabled: false
      assert_field "Amount paid", with: "35.40"
      assert_field "Description", with: "Club dinner"
      assert_selector ".selected-receipts li", text: File.basename(@pdf.path)
      assert_equal 1, page.evaluate_script("window.uploadAttempts")
    end
    click_button "Submit request"
    assert_current_path reimbursements_path
    assert_equal @pdf.size, @member.reimbursement_requests.sole.receipts_attachments.sole.byte_size
  end

  test "a lost success response cannot duplicate a request or attachment on a manual retry" do
    fail_next_upload("await original(url, options); throw new TypeError('Failed to fetch')")
    assert_difference [ "ReimbursementRequest.count", "ActiveStorage::Attachment.count" ], 1 do
      click_button "Submit request"
      assert_selector ".form-errors:focus", text: "The connection failed."
    end
    original = @member.reimbursement_requests.sole
    assert_no_difference [ "ReimbursementRequest.count", "ActiveStorage::Attachment.count", "ActiveStorage::Blob.count" ] do
      click_button "Submit request"
      assert_current_path reimbursements_path
      assert_text "No second request was created."
    end
    assert_equal original, @member.reimbursement_requests.sole
  end

  test "an upload rejected before Rails renders a form preserves the fields and selection" do
    fail_next_upload("return new Response('Too large', { status: 413 })")
    assert_no_difference "ReimbursementRequest.count" do
      click_button "Submit request"
      assert_selector ".form-errors:focus", text: "The upload was too large."
      assert_field "Description", with: "Club dinner"
      assert_selector ".selected-receipts li", text: File.basename(@pdf.path)
    end
  end

  private

  def fail_next_upload(failure)
    page.execute_script(<<~JS)
      const original = window.fetch.bind(window)
      window.uploadAttempts = 0
      window.fetch = async (url, options) => {
        if (options?.method?.toUpperCase() === "POST" && new URL(url, location).pathname === "/reimbursements") {
          window.uploadAttempts++
          if (window.uploadAttempts === 1) { #{failure} }
        }
        return original(url, options)
      }
    JS
  end
end

require "test_helper"

class ReimbursementsControllerTest < ActionDispatch::IntegrationTest
  test "signed-out visitors return to Reimbursements after login even without club membership" do
    get "/reimbursements"
    assert_redirected_to new_session_url(return_to: reimbursements_path)
    follow_redirect!
    assert_select "input[name=return_to][value='#{reimbursements_path}']"
    assert_select "a[href='#{reimbursements_path}']", count: 0

    post session_url, params: { email: users(:sam).email, password: "password", return_to: reimbursements_path }
    assert_redirected_to reimbursements_url
    follow_redirect!
    assert_select "h2", text: "Reimbursement Account"
    assert_account_warning(setup_link: false)
    assert_select ".reimbursement-account .payout-destination-value", count: 0
    assert_select "main > .panel:first-child h1", text: "Reimbursements"
    assert_select "main > .panel:first-child .reimbursement-choices a", count: 3
    assert_select "main > .panel:nth-child(2).reimbursement-account a[href=?]", edit_profile_payout_destination_path, text: "Add reimbursement account"
    assert_select "main a[href=?]", edit_profile_payout_destination_path, count: 1
    assert_select "main > .panel:nth-child(3) select#status"
  end

  test "Profile and Reimbursements show only the signed-in user's own account" do
    users(:alex).create_payout_destination!(wallet: "paypal", identifier: "wallet@example.com", confirmed_at: Time.current)
    users(:sam).create_payout_destination!(wallet: "venmo", identifier: "Sam-private", confirmed_at: Time.current)
    log_in_as(users(:alex))

    get profile_url, params: { user_id: users(:sam).id }
    assert_response :success
    assert_includes response.headers["Cache-Control"], "no-store"
    assert_select ".details-list .profile-reimbursement-account dt", "Reimbursement account"
    assert_select ".profile-reimbursement-account .payout-destination-value", "PayPal: wallet@example.com"
    assert_select ".profile-finance-links a[href=?]", edit_profile_payout_destination_path, text: "Edit reimbursement account", count: 1
    refute_includes response.body, "Sam-private"

    get reimbursements_url, params: { user_id: users(:sam).id }
    assert_response :success
    assert_select ".panel.reimbursement-account a[href=?]", edit_profile_payout_destination_path, text: "Edit reimbursement account"
    assert_select ".reimbursement-account .payout-destination-value", text: "PayPal: wallet@example.com" do
      assert_select "strong", text: "PayPal:"
    end
    refute_includes response.body, "Sam-private"
  end

  test "Profile and Reimbursements display a single leading at sign on Venmo and PayPal handles" do
    member = users(:sam)
    log_in_as member
    destination = member.create_payout_destination!(wallet: "venmo", identifier: "Crag42", confirmed_at: Time.current)
    [ "venmo", "paypal" ].each do |wallet|
      provider = PayoutDestination::WALLETS.fetch(wallet)
      destination.update!(wallet: wallet, identifier: "Crag42", paypal_recipient_type: ("PAYPAL_ME" if wallet == "paypal"))
      [ "Crag42", "@Crag42", "@@Crag42" ].each do |raw|
        # Older stored handles can include prefixes.
        destination.update_column(:identifier, raw)
        get profile_path
        assert_select ".profile-reimbursement-account .payout-destination-value", "#{provider}: @Crag42"
        get reimbursements_path
        assert_select ".reimbursement-account .payout-destination-value", "#{provider}: @Crag42"
        assert_equal raw, destination.reload.identifier
      end
      destination.update!(identifier: "climber@example.test", "#{wallet}_recipient_type": "EMAIL")
      get profile_path
      assert_select ".profile-reimbursement-account .payout-destination-value", "#{provider}: climber@example.test"
    end
  end

  test "only US phone recipients get national formatting in the member account panel" do
    member = users(:sam)
    log_in_as(member)
    destination = member.create_payout_destination!(wallet: "venmo", identifier: "4155550123", confirmed_at: Time.current)
    get reimbursements_path
    assert_select ".reimbursement-account .payout-destination-value", text: "Venmo: @4155550123"
    [ "venmo", "paypal" ].each do |wallet|
      destination.update!(wallet: wallet, identifier: "+14155550123", "#{wallet}_recipient_type": "PHONE")
      get reimbursements_path
      assert_select ".reimbursement-account .payout-destination-value", text: "#{PayoutDestination::WALLETS.fetch(wallet)}: (415) 555-0123"
      get profile_path
      assert_select ".profile-reimbursement-account .payout-destination-value", text: "#{PayoutDestination::WALLETS.fetch(wallet)}: (415) 555-0123"
      assert_equal "+14155550123", destination.reload.identifier_for_payout
    end
    destination.update!(identifier: "+442079460123")
    get profile_path
    assert_select ".profile-reimbursement-account .payout-destination-value", "PayPal: +442079460123"
    get reimbursements_path
    assert_select ".reimbursement-account .payout-destination-value", text: "PayPal: +442079460123"
    get edit_profile_payout_destination_path
    assert_select "#payout_destination_identifier[value='+442079460123']"
    assert_select "#payout_destination_paypal_recipient_type option[selected][value=PHONE]"
    assert_equal "+442079460123", destination.reload.identifier
  end

  test "history, chooser and both forms explain the payment requirement only without an account" do
    log_in_as(users(:sam))
    pages = [ reimbursements_path, new_reimbursement_path, new_reimbursement_path(request_type: "club_expense"),
      new_reimbursement_path(request_type: "campsite_registration") ]
    pages.each do |path|
      get path
      assert_account_warning(setup_link: path != reimbursements_path)
    end
    submit_expense(description: "")
    assert_response :unprocessable_entity
    assert_account_warning
    submit_request(fees_paid: "0")
    assert_response :unprocessable_entity
    assert_account_warning

    users(:sam).create_payout_destination!(wallet: "paypal", identifier: "wallet@example.com", confirmed_at: Time.current)
    pages.each do |path|
      get path
      assert_response :success
      assert_select ".reimbursement-account-warning", count: 0
    end
    submit_expense(description: "")
    assert_response :unprocessable_entity
    assert_select ".reimbursement-account-warning", count: 0
    submit_request(fees_paid: "0")
    assert_response :unprocessable_entity
    assert_select ".reimbursement-account-warning", count: 0
  end

  test "request forms and submissions require login" do
    get new_reimbursement_url
    assert_redirected_to new_session_url(return_to: new_reimbursement_path)
    assert_no_difference "ReimbursementRequest.count" do
      submit_request
      assert_redirected_to new_session_url(return_to: new_reimbursement_path)
    end
  end

  test "a signed-in nonmember can submit without Recreation.gov details or a payout account" do
    log_in_as(users(:sam))
    get new_reimbursement_url(request_type: "campsite_registration")
    assert_response :success
    assert_select "form[enctype='multipart/form-data']"
    assert_select "select[required] option[value='#{campgrounds(:upper_pines).id}']", text: "Upper Pines — Yosemite National Park"
    assert_select "#receipt-help", text: /10 MB each/
    assert_select "label[for=reimbursement_request_receipt_uploads]", text: /Confirmation receipts/
    assert_select "#receipt-note", count: 0
    assert_select "#reimbursement_request_paid_to", count: 0
    assert_select "input[type=file][multiple]:not([required])"
    assert_difference "ReimbursementRequest.count" do
      submit_request(user_id: users(:alex).id, paid_to: "Ignored")
    end
    assert_redirected_to reimbursements_path
    record = users(:sam).reimbursement_requests.sole
    assert record.campsite_registration?
    assert_nil record.paid_to
    assert_equal BigDecimal("72.15"), record.fees_paid
    assert_equal campgrounds(:hidden_valley), record.campground
    assert_not record.receipts.attached?
  end

  test "the chooser offers both forms and a club expense needs no campsite, payout account or receipt" do
    path = new_reimbursement_path(request_type: "club_expense")
    get path
    assert_redirected_to new_session_url(return_to: path)
    log_in_as(users(:sam))
    get new_reimbursement_path
    assert_select "h1", text: "What did you pay for?"
    assert_select "a[href=?]", new_reimbursement_path(request_type: "campsite_registration"), text: "Campsite registration"
    assert_select "a[href=?]", path, text: "Other club expenses"
    assert_select ".reimbursement-choices a > svg[aria-hidden=true][focusable=false]", count: 3
    assert_select "a[aria-describedby=campsite-help] svg.campfire + span", text: "Campsite registration"
    assert_select "a[aria-describedby=expense-help] svg.dining + span", text: "Other club expenses"
    assert_select "#expense-help", text: "Social events, food, firewood, and other things."
    get path
    assert_select "form .required-marker", count: 3
    assert_select "label[for=reimbursement_request_paid_to]", text: "Who did you pay?"
    assert_select "#reimbursement_request_paid_to:not([required])"
    assert_select "label[for=reimbursement_request_receipt_uploads]", text: "Receipt or documentation"
    assert_select "label[for=reimbursement_request_receipt_uploads] + #receipt-note", text: "Optional but very helpful in a speedy approval."
    assert_select "#receipt-help", text: /5 MB each/
    assert_select "input[required][type=date], input[required][type=number], textarea[required]", count: 3
    assert_select "input[type=file][multiple]:not([required])"
    assert_select "select, [data-controller=reimbursement]", count: 0
    assert_no_match(/Yosemite|Campground|Checkout Date/, response.body)
    assert_difference("ReimbursementRequest.count", 1) do
      submit_expense(user_id: users(:alex).id, status: "paid", campground_id: campgrounds(:upper_pines).id,
        arrival_date: "2026-07-01", campsite_id: campsites(:yosemite_a).id, field_confirmations: { user: 1 })
    end
    assert_redirected_to reimbursements_path
    record = users(:sam).reimbursement_requests.sole
    assert record.club_expense?
    assert record.pending?
    assert_empty record.field_confirmations
    assert_nil record.campground
    assert_nil record.campsite
    assert_nil record.arrival_date
    assert_nil record.paid_to
    assert_not record.receipts.attached?
    assert_equal Date.new(2026, 6, 30), record.expense_date
    assert_equal "Food for club social", record.description
    assert_equal 1234, record.registration_fee_cents
    submit_request(registration_number: "ABC")
    get reimbursements_path(status: "pending")
    assert_select "table[aria-label='Pending reimbursement requests'] tbody tr", count: 2
    assert_select "td[data-label=Date]", text: "6/30/26"
    assert_select "td", text: "$12.34"
    assert_select "strong", text: record.description
    assert_select "td[data-label=Expense] strong:only-child", text: "Hidden Valley"
    assert_select ".reimbursement-request-group", text: /Joshua Tree National Park|Registration #|ABC/, count: 0
    assert_select "td[data-label=Date] div", text: "Arrival · 7/1/26"
    assert_select "td[data-label=Date] div", text: "Checkout · 7/3/26"
    assert_select "td:last-child[data-label=Submitted]", text: PacificTime.date(record.created_at).strftime("%-m/%-d/%y")
  end

  test "a new form can be corrected and submitted once per member even if the redirect is lost" do
    member = users(:sam)
    log_in_as(member)
    path = new_reimbursement_path(request_type: "club_expense")
    get path
    key = css_select("#reimbursement_request_submission_key").sole["value"]
    assert_predicate key, :present?
    submit_expense(submission_key: key, description: " ")
    assert_response :unprocessable_entity
    assert_select "#reimbursement_request_submission_key[value=?]", key
    assert_difference [ "ReimbursementRequest.count", "ActiveStorage::Attachment.count", "ActiveStorage::Blob.count" ], 1 do
      submit_expense(submission_key: key, receipt_uploads: [ pdf_receipt ])
      assert_redirected_to reimbursements_path
      submit_expense(submission_key: key, fees_paid: "99", receipt_uploads: [ receipt ])
      assert_redirected_to reimbursements_path
      assert_match(/No second request/, flash[:notice])
    end
    record = member.reimbursement_requests.sole
    assert_equal 1234, record.registration_fee_cents
    assert_equal "application/pdf", record.receipts_attachments.sole.content_type
    get path
    assert_not_equal key, css_select("#reimbursement_request_submission_key").sole["value"]
    log_in_as(users(:alex))
    assert_difference "ReimbursementRequest.count" do
      submit_expense(submission_key: key)
    end
    assert_equal users(:alex), ReimbursementRequest.order(:id).last.user
  end

  test "new and edited expenses accept 1000 characters and reject 1001 without changing the saved description" do
    member = users(:sam)
    log_in_as(member)
    original = "A" * 1000
    submit_expense(description: original, paid_to: "B" * 255)
    assert_redirected_to reimbursements_path
    expense = member.reimbursement_requests.sole
    assert_equal original, expense.description
    [ new_reimbursement_path(request_type: "club_expense"), edit_reimbursement_path(expense) ].each do |path|
      get path
      assert_select "label[for=reimbursement_request_description]", text: /Description \(1,000 character limit\)/
      assert_select "label[for=reimbursement_request_description] .required-marker", text: "*"
      assert_select "textarea#reimbursement_request_description[required][maxlength='1000']"
      assert_select "#reimbursement_request_paid_to[maxlength='255']"
    end
    edited = "B" * 1000
    patch reimbursement_path(expense), params: { version: expense.review_version, reimbursement_request: { description: edited + "!" } }
    assert_response :unprocessable_entity
    assert_select ".form-errors", text: /1000/
    assert_equal original, expense.reload.description
    patch reimbursement_path(expense), params: { version: expense.review_version, reimbursement_request: { description: edited } }
    assert_redirected_to reimbursements_path
    assert_equal edited, expense.reload.description
    get reimbursement_path(expense)
    assert_select ".reimbursement-details dd", text: edited
  end

  test "invalid expense details and unsafe uploads redisplay the correct form" do
    log_in_as(users(:sam))
    assert_no_difference "ReimbursementRequest.count" do
      [ { expense_date: "2026-02-30" }, { description: "   " }, { description: "x" * 1001 }, { paid_to: "x" * 256 },
        { fees_paid: "0" }, { fees_paid: "1.234" }, { fees_paid: "21474836.48" },
        { receipt_uploads: [ receipt, Rack::Test::UploadedFile.new(Rails.root.join("README.md"), "image/jpeg") ] }
      ].each do |invalid|
        submit_expense(invalid)
        assert_response :unprocessable_entity
        assert_select ".form-errors li"
        assert_select "input[name='reimbursement_request[request_type]'][value=club_expense]"
        assert_select "label[for=reimbursement_request_receipt_uploads]", text: "Receipt or documentation"
        assert_select "#receipt-note", text: "Optional but very helpful in a speedy approval."
        assert_select "input[name='reimbursement_request[campground_id]'], select", count: 0
      end
      submit_request(request_type: "unsupported")
      assert_response :unprocessable_entity
      assert_select "h1", text: "What did you pay for?"
    end
  end

  test "the receipt limit is inclusive per file and stays at 10 MB for campsites" do
    log_in_as(users(:sam))
    assert_difference "ReimbursementRequest.count", 2 do
      submit_expense(receipt_uploads: [ receipt(size: 5.megabytes), receipt ])
      assert_redirected_to reimbursements_path
      assert_equal [ 5.megabytes, File.size(Rails.root.join("public/icon.png")) ].sort,
        users(:sam).reimbursement_requests.club_expense.sole.receipts.blobs.map(&:byte_size).sort
      submit_request(receipt_uploads: [ receipt(size: 10.megabytes) ])
      assert_redirected_to reimbursements_path
    end
    assert_no_difference [ "ReimbursementRequest.count", "ActiveStorage::Blob.count" ] do
      submit_expense(receipt_uploads: [ receipt, receipt(size: 5.megabytes + 1) ])
      assert_response :unprocessable_entity
      assert_select ".form-errors li", text: /5 MB or less each/
      assert_select "#receipt-help", text: /5 MB each/
      submit_request(receipt_uploads: [ receipt(size: 10.megabytes + 1) ])
      assert_response :unprocessable_entity
      assert_select ".form-errors li", text: /10 MB or less each/
    end
  end

  test "both forms accept PDFs and images and explain the receipt rules beside the chooser" do
    log_in_as(users(:sam))
    %w[club_expense campsite_registration].each do |type|
      get new_reimbursement_path(request_type: type)
      assert_select "input[type=file][multiple]" do |inputs|
        assert_equal (type == "club_expense" ? "receipt-note receipt-help" : "receipt-help"), inputs.first["aria-describedby"]
        assert_equal %w[application/pdf image/jpeg image/png image/webp], inputs.first["accept"].split(",").sort
      end
      assert_select "#receipt-help", text: /PDF/
    end
    blocks = css_select("#receipt-help > p").map { |p| p.text.strip }
    assert_equal 3, blocks.size
    assert_equal "At least one confirmation receipt is required for Recreation.gov campgrounds.", blocks.first
    assert_equal "Upload one or more images (JPG, PNG, or WebP) or PDFs showing the campground, dates, registration number, and fees paid. Files can be up to 10 MB each.", blocks.second
    assert_select "#receipt-help strong", count: 1, text: "campground, dates, registration number, and fees paid"
    assert_match(/\AGenerally, Recreation.gov/, blocks.last)
  end

  test "mixed receipts keep their order and PDFs are served only to the owner and finance" do
    member = users(:sam)
    log_in_as(member)
    submit_expense(receipt_uploads: [ pdf_receipt(name: "invoice.PDF", mime: "application/octet-stream"), receipt ])
    assert_redirected_to reimbursements_path
    expense = member.reimbursement_requests.sole
    pdf, image = expense.receipts_attachments
    assert_equal [ "application/pdf", "image/png" ], [ pdf.content_type, image.content_type ]
    assert_equal "test", pdf.blob.service_name
    member_path = receipt_reimbursement_path(expense, pdf)
    finance_path = receipt_admin_reimbursement_request_path(expense, pdf)
    get reimbursements_path
    assert_pdf_link(member_path, text: "Image 1")
    assert_select "td[data-label=Attachments] a[aria-haspopup=dialog]", text: "Image 2"
    assert_select "dialog img[src=?]", receipt_reimbursement_path(expense, image)
    get reimbursement_path(expense)
    assert_pdf_link(member_path)
    assert_inline_pdf(member_path)

    submit_expense(description: "Other expense")
    other = member.reimbursement_requests.where.not(id: expense.id).sole
    get receipt_reimbursement_path(other, pdf)
    assert_response :not_found
    log_in_as(users(:alex))
    get member_path
    assert_response :not_found
    get finance_path
    assert_redirected_to root_path
    assign_role(users(:alex), :finance_admin)
    get edit_admin_reimbursement_request_path(expense)
    assert_select ".expense-receipts figure:first-child" do
      assert_select "iframe[title='Receipt 1 (PDF)'][src^=?]", finance_path
      assert_select "a[href=?][target=_blank][rel~=noopener][data-turbo=false]", finance_path, text: "Open PDF"
    end
    assert_select ".expense-receipts figure:last-child .confirmation-preview img[src=?]:not([hidden])", receipt_admin_reimbursement_request_path(expense, image)
    assert_inline_pdf(finance_path)
    get receipt_admin_reimbursement_request_path(other, pdf)
    assert_response :not_found
  end

  test "a PDF alone satisfies the Recreation.gov receipt rule and opens from finance review and add to trip" do
    member = users(:sam)
    log_in_as(member)
    submit_request(campground_id: campgrounds(:upper_pines).id, campsite_number: "A3",
      registration_number: "R-567", receipt_uploads: [ pdf_receipt ])
    assert_redirected_to reimbursements_path
    record = member.reimbursement_requests.sole
    pdf = record.receipts_attachments.sole
    get reimbursements_path
    assert_pdf_link(receipt_reimbursement_path(record, pdf), text: "Image 1")
    log_in_as(assign_role(users(:alex), :platform_admin))
    get edit_admin_reimbursement_request_path(record)
    assert_select ".finance-reservation-receipts iframe[title='Receipt 1 (PDF)']"
    assert_select ".finance-reservation-receipts a[href=?][target=_blank][rel~=noopener][data-turbo=false]", receipt_admin_reimbursement_request_path(record, pdf), text: "Open PDF"
    assert_select ".finance-reservation + .finance-reservation-receipts:last-child"
    [ edit_admin_campsite_review_path(record), new_admin_reimbursement_request_campsite_path(record) ].each do |path|
      get path
      assert_response :success
      assert_pdf_link(receipt_admin_campsite_review_path(record, pdf))
      assert_select ".confirmation-preview, .confirmation-tabs button, iframe", count: 0
    end
  end

  test "fake, truncated or mislabeled PDFs reject the whole selection" do
    log_in_as(users(:sam))
    assert_no_difference [ "ReimbursementRequest.count", "ActiveStorage::Blob.count" ] do
      [ pdf_receipt(bytes: "<html>Not a receipt</html>"), pdf_receipt(bytes: "%PDF-1.7\nIncomplete"),
        pdf_receipt(bytes: File.binread(Rails.root.join("public/icon.png"))),
        pdf_receipt(name: "receipt.html", mime: "application/pdf") ].each do |bad_file|
        submit_expense(receipt_uploads: [ receipt, bad_file ])
        assert_response :unprocessable_entity
        assert_select ".form-errors li", text: /PDF, JPG, PNG, or WebP files of 5 MB or less each/
        assert_select ".payout-field-error", text: /select your receipts again/
      end
    end
  end

  test "PDF size limits are inclusive and follow the expense type" do
    log_in_as(users(:sam))
    [ [ :submit_expense, 5 ], [ :submit_request, 10 ] ].each do |submission, limit|
      assert_difference "ReimbursementRequest.count" do
        send(submission, receipt_uploads: [ pdf_receipt(size: limit.megabytes) ])
        assert_redirected_to reimbursements_path
      end
      assert_no_difference "ReimbursementRequest.count" do
        send(submission, receipt_uploads: [ pdf_receipt(size: limit.megabytes + 1) ])
        assert_response :unprocessable_entity
        assert_select ".form-errors li", text: /#{limit} MB or less each/
      end
    end
  end

  test "existing large expense receipts can still be read and reviewed" do
    member = users(:sam)
    expense = member.reimbursement_requests.create!(request_type: "club_expense", expense_date: "2026-06-30",
      description: "Party supplies", fees_paid: "8.25")
    expense.receipts.attach(io: receipt(size: 6.megabytes).tempfile, filename: "older.png", content_type: "image/png")
    log_in_as(member)
    get receipt_reimbursement_path(expense, expense.receipts_attachments.sole)
    assert_response :success
    assert_equal 6.megabytes, response.body.bytesize
    assert expense.reload.valid?
  end

  test "optional expense receipts are visible only to the owner and finance" do
    log_in_as(users(:sam))
    submit_expense(paid_to: "  Summit Market  ", receipt_uploads: [ receipt, receipt ])
    record = users(:sam).reimbursement_requests.sole
    assert_equal 2, record.receipts.count
    assert_equal "Summit Market", record.paid_to
    attachment = record.receipts_attachments.first
    get reimbursements_path
    assert_select "img[alt=?]", "Image 1 for #{record.description}"
    assert_select "td[data-label=Expense] strong", text: "Summit Market"
    get receipt_reimbursement_path(record, attachment)
    assert_response :success
    assert_includes response.headers["Cache-Control"], "no-store"
    log_in_as(users(:alex))
    get receipt_reimbursement_path(record, attachment)
    assert_response :not_found
    get receipt_admin_reimbursement_request_path(record, attachment)
    assert_redirected_to root_path
    assign_role(users(:alex), :finance_admin)
    get edit_admin_reimbursement_request_path(record)
    assert_select ".confirmation-preview img", count: 2
    get receipt_admin_reimbursement_request_path(record, attachment)
    assert_response :success
    assert_equal "image/png", response.media_type
    assert_includes response.headers["Cache-Control"], "no-store"
  end

  test "flagged non-Yosemite campgrounds require both numbers and a receipt on submission and every member edit" do
    member = users(:sam)
    log_in_as(member)
    campground = campgrounds(:hidden_valley)
    campground.update!(recreation_gov: true)
    assert_equal "Joshua Tree National Park", campground.location
    missing = { campsite_number: "  ", registration_number: "  ", receipt_uploads: [ "" ], recreation_gov: "0" }
    assert_no_difference "ReimbursementRequest.count" do
      submit_request(missing)
      assert_required_campsite_details
      submit_request(campsite_number: "15", registration_number: "R123")
      assert_response :unprocessable_entity
      assert_select ".form-errors li", text: /confirmation receipt/
    end
    submit_request(campsite_number: "15", registration_number: "R123", receipt_uploads: [ pdf_receipt ])
    assert_redirected_to reimbursements_path
    record = member.reimbursement_requests.sole
    original = record.receipts_attachments.sole
    get edit_reimbursement_path(record)
    assert_select "#reimbursement_request_campsite_number[required]"
    assert_select "#reimbursement_request_registration_number[required]"
    assert_select "input[type=file]:not([required])"
    patch reimbursement_path(record), params: { version: record.review_version,
      reimbursement_request: missing.merge(remove_receipt_ids: [ original.id ]) }
    assert_required_campsite_details
    assert_equal original, record.reload.receipts_attachments.sole
    patch reimbursement_path(record), params: { version: record.review_version,
      reimbursement_request: { registration_number: "   ", campsite_number: "   " } }
    assert_response :unprocessable_entity
    assert_select ".form-errors li", count: 2
    patch reimbursement_path(record), params: { version: record.review_version,
      reimbursement_request: { registration_number: "R234" } }
    assert_redirected_to reimbursements_path
    assert_equal "R234", record.reload.registration_number
    assert_equal original, record.receipts_attachments.sole
    unflagged = Campground.create!(name: "Pine Ridge", location: "Yosemite National Park")
    patch reimbursement_path(record), params: { version: record.review_version,
      reimbursement_request: missing.merge(campground_id: unflagged.id, remove_receipt_ids: [ original.id ]) }
    assert_redirected_to reimbursements_path
    assert_not record.reload.receipts.attached?
    assert_nil record.campsite_number
    patch reimbursement_path(record), params: { version: record.review_version,
      reimbursement_request: { campground_id: campground.id } }
    assert_required_campsite_details
    assert_equal unflagged, record.reload.campground
  end

  test "an unmarked Yosemite campground permits blank numbers and receipts on submission and edit" do
    campground = campgrounds(:upper_pines)
    campground.update!(recreation_gov: false)
    log_in_as(users(:sam))
    submit_request(campground_id: campground.id)
    assert_redirected_to reimbursements_path
    record = users(:sam).reimbursement_requests.sole
    assert_not record.confirmation_required?
    get edit_reimbursement_path(record)
    assert_select "input[data-reimbursement-target=conditional][required], input[type=file][required]", count: 0
    patch reimbursement_path(record), params: { version: record.review_version,
      reimbursement_request: { fees_paid: "15", campsite_number: " ", registration_number: " " } }
    assert_redirected_to reimbursements_path
    assert_equal 1500, record.reload.registration_fee_cents
    assert_nil record.registration_number
    assert_nil record.campsite_number
    assert_not record.receipts.attached?
  end

  test "a marked campground requires a registration number and receipt and accepts multiple images" do
    log_in_as(users(:alex))
    yosemite = { campground_id: campgrounds(:upper_pines).id, campsite_number: " 007A " }
    assert_no_difference "ReimbursementRequest.count" do
      submit_request(yosemite.merge(campsite_number: " ", registration_number: "00123", receipt_uploads: [ receipt ]))
      assert_response :unprocessable_entity
      assert_select ".form-errors li", text: /Campsite number/
      assert_select "input[name='reimbursement_request[campsite_number]'][required]"
      submit_request(yosemite.merge(registration_number: " ", receipt_uploads: [ "" ]))
      assert_response :unprocessable_entity
      assert_select "input[name='reimbursement_request[registration_number]'][required]"
      assert_select "input[type=file][required]"
      assert_select ".form-errors li", text: /Registration number/
      assert_select ".form-errors li", text: /Receipts/
      submit_request(yosemite.merge(registration_number: "00123"))
      assert_response :unprocessable_entity
      submit_request(yosemite.merge(receipt_uploads: [ receipt ]))
      assert_response :unprocessable_entity
    end
    assert_difference "ReimbursementRequest.count" do
      submit_request(yosemite.merge(registration_number: " 00123 ", receipt_uploads: [ receipt, receipt ]))
    end
    assert_redirected_to reimbursements_path
    record = users(:alex).reimbursement_requests.sole
    assert_equal "007A", record.campsite_number
    assert_equal "00123", record.registration_number
    assert_equal 2, record.receipts.count
  end

  test "invalid campgrounds, dates, fees and disguised non-images are rejected" do
    log_in_as(users(:sam))
    assert_no_difference "ReimbursementRequest.count" do
      [ { campground_id: -1 }, { arrival_date: "" }, { checkout_date: "2026-07-01" },
        { fees_paid: "" }, { fees_paid: "-1" }, { fees_paid: "2.001" },
        { receipt_uploads: [ Rack::Test::UploadedFile.new(Rails.root.join("README.md"), "image/jpeg") ] }
      ].each do |invalid|
        submit_request(invalid)
        assert_response :unprocessable_entity
        assert_select ".form-errors li"
      end
    end
  end

  test "old request history links redirect to Reimbursements" do
    log_in_as(users(:sam))
    get requests_reimbursements_path
    assert_redirected_to reimbursements_path
  end

  test "request history requires login and offers a first request" do
    get reimbursements_path
    assert_redirected_to new_session_url(return_to: reimbursements_path)
    log_in_as(users(:sam))
    get reimbursements_path
    assert_response :success
    assert_select "p", text: /haven’t submitted/
    assert_select ".reimbursement-choices a", count: 3
  end

  test "club expense history leads with the payee or falls back to the description in every status" do
    member = users(:sam)
    log_in_as(member)
    ReimbursementRequest::STATUSES.each do |status|
      fields = { request_type: "club_expense", status: status, expense_date: "2026-06-30", fees_paid: "12.34" }
      fields[:denial_reason] = "Duplicate" if status == "denied"
      member.reimbursement_requests.create!(fields.merge(description: "Social snacks", paid_to: "Summit Market", created_at: Time.utc(2026, 7, 5, 3)))
      member.reimbursement_requests.create!(fields.merge(description: "Firewood", created_at: Time.utc(2027, 1, 1, 7)))
    end

    get reimbursements_path
    assert_response :success
    ReimbursementRequest::STATUSES.each do |status|
      assert_select "table[aria-label='#{status.humanize} reimbursement requests']" do |tables|
        columns = [ "Expense", "Date", "Amount paid", "Attachments" ]
        columns << "Denial reason" if status == "denied"
        columns << "Submitted"
        assert_equal columns, tables.first.css("thead th").map(&:text)
        tables.first.css("tbody tr").each { |row| assert_equal columns, row.css("td").map { |cell| cell["data-label"] } }
        assert_select "td[data-label=Submitted] time[datetime='2026-07-04']", text: "7/4/26"
        assert_select "td[data-label=Submitted] time[datetime='2026-12-31']", text: "12/31/26"
        assert_select "td[data-label=Expense] strong:first-child", text: "Summit Market", count: 1
        assert_select "td[data-label=Expense] strong + div:last-child", text: "Social snacks", count: 1
        assert_select "td[data-label=Expense] strong:only-child", text: "Firewood", count: 1
        assert_select "td[data-label=Expense]", text: /Other club expense/, count: 0
      end
    end
  end

  test "requests appear pending, paid, then denied with newest first in each group" do
    log_in_as(users(:sam))
    submit_request(campsite_number: "FIRST", status: "paid")
    assert users(:sam).reimbursement_requests.sole.pending?
    submit_request(campsite_number: "SECOND")
    submit_request(campsite_number: "THIRD")
    submit_request(campsite_number: "FOURTH")
    %w[FIFTH SIXTH].each do |number|
      submit_request(campsite_number: number)
      users(:sam).reimbursement_requests.find_by!(campsite_number: number).update!(status: :denied, denial_reason: "Duplicate reservation")
    end
    %w[THIRD FOURTH].each do |number|
      users(:sam).reimbursement_requests.find_by!(campsite_number: number).paid!
    end

    get reimbursements_path
    assert_response :success
    assert_select "table[aria-label='Denied reimbursement requests']" do
      assert_select "th", text: "Denial reason"
      assert_select "td[data-label='Denial reason'] button[aria-haspopup='dialog']", text: "Reason", count: 2
    end
    assert_select "dialog .denial-reason", text: "Duplicate reservation", count: 2
    assert_select "dialog dd", text: "Not recorded", count: 2
    headings = css_select(".reimbursement-account h2, .reimbursement-request-group > h2")
    assert_equal [ "Reimbursement Account", "Pending", "Paid", "Denied" ], headings.map(&:text)
    assert_equal %w[SECOND FIRST FOURTH THIRD SIXTH FIFTH], history_campsite_numbers
    assert_select "table[aria-label='Pending reimbursement requests'] tbody tr", count: 2
    assert_select "table[aria-label='Paid reimbursement requests'] tbody tr", count: 2
    assert_select "table[aria-label='Denied reimbursement requests'] tbody tr", count: 2
    assert_select "select#status option[selected][value=all]"

    %w[pending paid denied].each do |status|
      get reimbursements_path(status: status)
      assert_equal [ status.humanize ], css_select(".reimbursement-request-group > h2").map(&:text)
      assert_select "tbody tr", count: 2
    end
  end

  test "history and receipt access are limited to the requester" do
    log_in_as(users(:alex))
    submit_request(campsite_number: "PRIVATE", receipt_uploads: [ receipt ])
    other = users(:alex).reimbursement_requests.sole
    other_image = other.receipts_attachments.sole

    log_in_as(users(:sam))
    submit_request(campsite_number: "EARLIER")
    submit_request(campsite_number: "LATEST", receipt_uploads: [ receipt, receipt ])
    latest = users(:sam).reimbursement_requests.find_by!(campsite_number: "LATEST")
    get reimbursements_path, params: { user_id: users(:alex).id, status: "pending" }
    assert_response :success
    assert_equal %w[LATEST EARLIER], history_campsite_numbers
    assert_select "td[data-label=Attachments] a", count: 2
    assert_select "td[data-label=Actions], th", text: "Actions", count: 0
    assert_select "td[data-label=Expense] strong a[aria-haspopup=dialog][data-turbo-frame=reimbursement_detail]", count: 2
    assert_select "dialog.reimbursement-dialog turbo-frame#reimbursement_detail", count: 1
    assert_select "a[href=?]", reimbursement_path(latest), text: "Hidden Valley"
    assert_select "a", text: "Edit", count: 0
    assert_select "td", text: "$72.15", count: 2
    refute_includes response.body, "PRIVATE"

    get receipt_reimbursement_path(latest, latest.receipts_attachments.first)
    assert_response :success
    assert_equal "image/png", response.media_type
    assert_equal File.binread(Rails.root.join("public/icon.png")), response.body.b
    assert_includes response.headers["Cache-Control"], "no-store"

    get receipt_reimbursement_path(other, other_image)
    assert_response :not_found
    get receipt_reimbursement_path(latest, other_image)
    assert_response :not_found
  end

  test "members can edit only their own pending request and only its own type of expense fields" do
    member = users(:sam)
    log_in_as(member)
    submit_expense(paid_to: "Summit Market", receipt_uploads: [ pdf_receipt ])
    expense = member.reimbursement_requests.sole
    proof = expense.receipts_attachments.sole
    reviewer = users(:alex)
    legacy_checks = expense.review_fields.index_with { reviewer.id }
    expense.update!(field_confirmations: legacy_checks, last_confirmed_by: reviewer)
    version = expense.review_version
    get reimbursement_path(expense)
    assert_response :success
    assert_select "h1", text: "Reimbursement details"
    assert_select "a[href=?]", edit_reimbursement_path(expense), text: "Edit"
    assert_select ".reimbursement-detail-actions button[aria-haspopup=dialog]", text: "Withdraw request"
    assert_select ".withdrawal-dialog form[action=?]", withdraw_reimbursement_path(expense)
    assert_select "a[href=?]", reimbursements_path, text: "Back to reimbursements"
    get reimbursement_path(expense), headers: { "Turbo-Frame" => "reimbursement_detail" }
    assert_response :success
    assert_select "turbo-frame#reimbursement_detail" do
      assert_select "dd", text: "Summit Market"
      assert_select "dd", text: "Food for club social"
      assert_select "a[href=?][target=_blank]", receipt_reimbursement_path(expense, proof)
      assert_select "a[href=?][data-turbo-frame=reimbursement_detail]", edit_reimbursement_path(expense)
    end
    get edit_reimbursement_path(expense)
    assert_response :success
    assert_account_warning
    assert_select "form[action=?] input[name=version][value=?]", reimbursement_path(expense), version
    assert_select "input[value='Summit Market']"
    assert_select "a[href=?][target=_blank]", receipt_reimbursement_path(expense, proof)
    assert_select "input[name='reimbursement_request[request_type]'], #reimbursement_request_campground_id", count: 0
    assert_select "a[href=?]", reimbursements_path, text: "Cancel"

    patch reimbursement_path(expense), params: { version: version, reimbursement_request: {
      paid_to: "  Summit Market ", fees_paid: "12.34", receipt_uploads: [ "" ]
    } }
    assert_redirected_to reimbursements_path
    assert_equal legacy_checks, expense.reload.field_confirmations, "A save without changes should retain historical checks"

    patch reimbursement_path(expense), params: { version: version, reimbursement_request: {
      paid_to: " Canyon Store ", expense_date: "2026-07-01", description: "Ice", fees_paid: "13.45",
      user_id: reviewer.id, status: "paid", request_type: "campsite_registration", denial_reason: "forged",
      campsite_id: campsites(:yosemite_a).id, campground_id: campgrounds(:upper_pines).id, last_confirmed_by_id: member.id,
      field_confirmations: { fees_paid: member.id }, receipts: [ "forged" ]
    } }
    assert_redirected_to reimbursements_path
    expense.reload
    assert_equal [ member, "club_expense", "pending", nil, nil, nil ],
      [ expense.user, expense.request_type, expense.status, expense.campsite, expense.campground, expense.denial_reason ]
    assert_equal [ "Canyon Store", "Ice", Date.new(2026, 7, 1), 1345 ],
      [ expense.paid_to, expense.description, expense.expense_date, expense.registration_fee_cents ]
    assert_empty expense.field_confirmations
    assert_nil expense.last_confirmed_by
    assert_equal proof, expense.receipts_attachments.sole
    patch reimbursement_path(expense), params: { version: version, reimbursement_request: { description: "Stale" } }
    assert_redirected_to reimbursements_path
    assert_match(/changed/, flash[:alert])
    assert_equal "Ice", expense.reload.description
  end

  test "receipt edits add, remove and replace only saved receipts on this request, atomically" do
    log_in_as(users(:sam))
    submit_expense(receipt_uploads: [ receipt ])
    expense = users(:sam).reimbursement_requests.sole
    first = expense.receipts_attachments.sole
    submit_request(receipt_uploads: [ receipt ])
    other = users(:sam).reimbursement_requests.campsite_registration.sole.receipts_attachments.sole
    path = reimbursement_path(expense)
    version = expense.review_version
    patch path, params: { version: version, reimbursement_request: { remove_receipt_ids: [ other.id ], fees_paid: "100" } }
    assert_response :not_found
    assert_equal 1234, expense.reload.registration_fee_cents
    assert other.reload.persisted?
    assert_no_difference "ActiveStorage::Blob.count" do
      [ { fees_paid: "-2", receipt_uploads: [ pdf_receipt ] }, { receipt_uploads: [ receipt(size: 5.megabytes + 1) ] },
        { receipt_uploads: [ pdf_receipt(bytes: "pretend") ] }, { receipt_uploads: [ other.blob.signed_id ] } ].each do |fields|
        patch path, params: { version: version, reimbursement_request: fields.merge(remove_receipt_ids: [ first.id ]) }
        assert_response :unprocessable_entity
        assert_select ".form-errors"
        assert_select "input[name=version][value=?]", version
        assert_select ".saved-receipt input[checked][value=?]", first.id.to_s
        assert_select ".payout-field-error", text: /new files again/
        assert_equal first, expense.reload.receipts_attachments.sole
      end
    end

    patch path, params: { version: version, reimbursement_request: { receipt_uploads: [ pdf_receipt ] } }
    assert_redirected_to reimbursements_path
    assert_equal [ "application/pdf", "image/png" ], expense.reload.receipts_attachments.map(&:content_type).sort
    assert_includes expense.receipts_attachments, first
    assert_not_equal version, expense.review_version
    patch path, params: { version: expense.review_version, reimbursement_request: { remove_receipt_ids: [ first.id ] } }
    assert_redirected_to reimbursements_path
    pdf = expense.reload.receipts_attachments.sole
    assert_inline_pdf(receipt_reimbursement_path(expense, pdf))
    get receipt_reimbursement_path(expense, first)
    assert_response :not_found
    patch path, params: { version: expense.review_version, reimbursement_request: { remove_receipt_ids: [ pdf.id ] } }
    assert_redirected_to reimbursements_path
    assert_not expense.reload.receipts.attached?
  end

  test "campsite edits enforce Recreation.gov rules on the remaining receipts and reservation fields" do
    log_in_as(users(:sam))
    submit_request
    record = users(:sam).reimbursement_requests.sole
    path = reimbursement_path(record)
    fields = { campground_id: campgrounds(:upper_pines).id, arrival_date: "2026-08-02", checkout_date: "2026-08-03",
      request_type: "club_expense", paid_to: "Ignored" }
    patch path, params: { version: record.review_version, reimbursement_request: fields }
    assert_response :unprocessable_entity
    assert_select ".form-errors li", text: /Campsite number/
    assert_select ".form-errors li", text: /Registration number/
    assert_select ".form-errors li", text: /Receipts/
    assert_select "input[type=file][required]"
    fields.merge!(campsite_number: "A1", registration_number: "0005", receipt_uploads: [ pdf_receipt ])
    patch path, params: { version: record.review_version, reimbursement_request: fields }
    assert_redirected_to reimbursements_path
    assert record.reload.confirmation_required?
    assert_nil record.paid_to
    assert_equal "A1", record.campsite_number
    assert_equal Date.new(2026, 8, 2), record.arrival_date
    original = record.receipts_attachments.sole
    get edit_reimbursement_path(record)
    assert_select "input[type=file]:not([required])"
    assert_select "#reimbursement_request_paid_to", count: 0
    patch path, params: { version: record.review_version, reimbursement_request: { fees_paid: "85.50", receipt_uploads: [ "" ] } }
    assert_redirected_to reimbursements_path
    assert_equal 8550, record.reload.registration_fee_cents
    assert_equal original, record.receipts_attachments.sole
    remove = { remove_receipt_ids: [ original.id ] }
    patch path, params: { version: record.review_version, reimbursement_request: remove }
    assert_response :unprocessable_entity
    assert_select "input[type=file][required]"
    assert_select ".form-errors li", text: /at least one/
    assert_equal original, record.reload.receipts_attachments.sole
    patch path, params: { version: record.review_version, reimbursement_request: remove.merge(receipt_uploads: [ receipt(size: 6.megabytes) ]) }
    assert_redirected_to reimbursements_path
    assert_equal "image/png", record.reload.receipts_attachments.sole.content_type
  end

  test "edit and update require the owner and reject linked, paid and denied requests even from open forms" do
    member = users(:sam)
    log_in_as(member)
    submit_request
    record = member.reimbursement_requests.sole
    edit_path = edit_reimbursement_path(record)
    path = reimbursement_path(record)
    params = { version: record.review_version, reimbursement_request: { fees_paid: "500" } }
    delete session_url
    get edit_path
    assert_redirected_to new_session_path(return_to: edit_path)
    patch path, params: params
    assert_redirected_to new_session_path(return_to: reimbursements_path)
    patch withdraw_reimbursement_path(record), params: params
    assert_redirected_to new_session_path(return_to: reimbursements_path)
    log_in_as(assign_role(users(:alex), :finance_admin))
    get reimbursement_path(record), headers: { "Turbo-Frame" => "reimbursement_detail" }
    assert_response :not_found
    get edit_path
    assert_response :not_found
    patch path, params: params
    assert_response :not_found
    patch withdraw_reimbursement_path(record), params: params
    assert_response :not_found
    log_in_as(member)
    [ { campsite: campsites(:yosemite_a) }, { campsite: nil, status: "paid" }, { status: "denied", denial_reason: "Duplicate" } ].each do |state|
      record.update!(state)
      get reimbursements_path
      assert_select "a[href=?]", edit_path, count: 0
      assert_select "a[href=?]", path, text: "Hidden Valley"
      [ path, edit_path ].each do |url|
        get url, headers: { "Turbo-Frame" => "reimbursement_detail" }
        assert_response :success
        assert_select "turbo-frame#reimbursement_detail" do
          assert_select "dd", text: record.status.humanize
          assert_select "dd", text: "Joshua Tree National Park"
          assert_select "dd", text: "Duplicate" if record.denied?
          assert_select "p", text: /added to a trip/ if record.campsite_id?
          assert_select "form, a[href=?]", edit_path, count: 0
        end
      end
      get edit_path
      assert_redirected_to reimbursements_path
      [ params[:version], record.review_version ].each do |version|
        patch path, params: params.merge(version: version)
        assert_redirected_to reimbursements_path
        assert_equal 7215, record.reload.registration_fee_cents
        patch withdraw_reimbursement_path(record), params: { version: version }
        assert_redirected_to reimbursements_path
        assert_not record.reload.withdrawn?
      end
    end
  end

  test "withdrawal preserves both kinds of request, their saved fields and receipts, and requires a current version" do
    member = users(:sam)
    log_in_as(member)
    submit_expense(paid_to: "Market", receipt_uploads: [ receipt ])
    submit_request(campground_id: campgrounds(:upper_pines).id, registration_number: "R-12",
      campsite_number: "A12", receipt_uploads: [ pdf_receipt ])
    member.reimbursement_requests.each do |record|
      path = withdraw_reimbursement_path(record)
      saved_receipt = record.receipts_attachments.sole
      get edit_reimbursement_path(record)
      assert_select "dialog.withdrawal-dialog form[action=?]", path do
        assert_select "input[name=version][value=?]", record.review_version
        assert_select "input[type=submit][value='Withdraw request'][data-turbo-submits-with]"
        assert_select "button[autofocus]", text: "Cancel"
        assert_select "input[name^='reimbursement_request']", count: 0
      end
      stale = record.review_version
      record.update!(fees_paid: "15.50")
      [ nil, stale ].each do |version|
        patch path, params: { version: version }
        assert_redirected_to reimbursements_path
        assert record.reload.pending?
      end
      original = record.attributes.except("updated_at", "status")
      version = record.review_version
      patch path, params: { version: version, reimbursement_request: { fees_paid: "0", description: "Changed",
        status: "paid", user_id: users(:alex).id, remove_receipt_ids: [ saved_receipt.id ] } }
      assert_redirected_to reimbursements_path(status: "withdrawn")
      assert record.reload.withdrawn?
      assert_equal original, record.attributes.except("updated_at", "status")
      assert_equal saved_receipt, record.receipts_attachments.sole
      get receipt_reimbursement_path(record, saved_receipt)
      assert_response :success
      patch path, params: { version: version }
      assert_redirected_to reimbursements_path
      get edit_reimbursement_path(record)
      assert_redirected_to reimbursements_path
      patch reimbursement_path(record), params: { version: record.reload.review_version, reimbursement_request: { fees_paid: "45" } }
      assert_equal 1550, record.reload.registration_fee_cents
      assert record.withdrawn?
    end

    get reimbursements_path(status: "pending")
    assert_select "tbody tr", count: 0
    get reimbursements_path(status: "withdrawn")
    assert_select "table[aria-label='Withdrawn reimbursement requests'] tbody tr", count: 2
    assert_select "a[aria-current=page]", text: "Withdrawn"
    get reimbursements_path
    assert_select ".reimbursement-request-group h2", text: "Withdrawn"
  end

  private

  def assert_required_campsite_details
    assert_response :unprocessable_entity
    assert_select ".form-errors li", text: /Campsite number/
    assert_select ".form-errors li", text: /Registration number/
    assert_select ".form-errors li", text: /confirmation receipt/
    %w[campsite_number registration_number receipt_uploads].each do |field|
      assert_select "#reimbursement_request_#{field}[required]"
      assert_select "label[for=reimbursement_request_#{field}] span:not([hidden]) > .required-marker"
    end
  end

  def history_campsite_numbers
    css_select("td[data-label=Expense] strong + div").map { |site| site.text.delete_prefix("Campsite #") }
  end

  def pdf_bytes
    @pdf_bytes ||= Prawn::Document.new { |pdf| pdf.text "Club receipt" }.render.b
  end

  def pdf_receipt(bytes: pdf_bytes, size: nil, name: "invoice.pdf", mime: "application/pdf")
    bytes = bytes.sub("startxref", " " * (size - bytes.bytesize) + "startxref") if size
    Rack::Test::UploadedFile.new(StringIO.new(bytes), mime, true, original_filename: name)
  end

  def assert_pdf_link(path, text: "Receipt 1 (PDF)")
    assert_select "a[href=?][target=_blank][rel~=noopener][data-turbo=false]", path, text: text do |links|
      assert_equal "#{text.delete_suffix(' (PDF)')} (PDF), opens in a new tab", links.sole["aria-label"]
    end
    assert_select "img[src=?]", path, count: 0
  end

  def assert_inline_pdf(path)
    get path
    assert_response :success
    assert_equal "application/pdf", response.media_type
    assert_equal pdf_bytes, response.body.b
    assert_match(/\Ainline/, response.headers["Content-Disposition"])
    assert_equal "nosniff", response.headers["X-Content-Type-Options"]
    assert_includes response.headers["Cache-Control"], "no-store"
  end

  def assert_account_warning(setup_link: true)
    assert_select ".reimbursement-account-warning.warning-status[role=status]", count: 1 do
      assert_select "svg.open-carabiner[aria-hidden=true][focusable=false] + span", count: 1
      assert_select "strong", text: "You haven’t set up a Venmo or PayPal reimbursement account yet."
      assert_select "a[href=?]", edit_profile_payout_destination_path, text: "Set up a reimbursement account", count: setup_link ? 1 : 0
    end
    assert_select ".reimbursement-account-warning", text: /You can submit a request now, but Cragmont can’t pay you until you set up an account.*where to send your payment/m
  end

  def receipt(size: nil)
    Rack::Test::UploadedFile.new(Rails.root.join("public/icon.png"), "image/png").tap do |file|
      file.tempfile.truncate(size) if size
    end
  end

  def submit_expense(overrides = {})
    fields = { request_type: "club_expense", expense_date: "2026-06-30", description: "  Food for club social  ", fees_paid: "12.34" }
    post reimbursements_url, params: { reimbursement_request: fields.merge(overrides) }
  end

  def submit_request(overrides = {})
    fields = { campground_id: campgrounds(:hidden_valley).id, arrival_date: "2026-07-01",
      checkout_date: "2026-07-03", fees_paid: "72.15" }
    post reimbursements_url, params: { reimbursement_request: fields.merge(overrides) }
  end
end

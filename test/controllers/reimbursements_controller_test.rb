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
    assert_select "p", text: "Choose where Cragmont should send your campsite reimbursements."
    assert_select "a[href='#{edit_profile_payout_destination_path}']", text: "Manage reimbursement account"
  end

  test "only the signed-in user's account appears and only on Reimbursements" do
    users(:alex).create_payout_destination!(wallet: "paypal", identifier: "wallet@example.com", confirmed_at: Time.current)
    users(:sam).create_payout_destination!(wallet: "venmo", identifier: "Sam-private", confirmed_at: Time.current)
    log_in_as(users(:alex))

    get profile_url
    assert_response :success
    assert_select "h2", text: "Reimbursement Account", count: 0
    assert_select "a[href='#{edit_profile_payout_destination_path}']", count: 0
    refute_includes response.body, "wallet@example.com"

    get reimbursements_url, params: { user_id: users(:sam).id }
    assert_response :success
    assert_select ".payout-destination-value", text: "PayPal · wallet@example.com"
    refute_includes response.body, "Sam-private"
  end

  test "both request pages link to account setup only when the signed-in user needs it" do
    log_in_as(users(:sam))
    pages = [ new_reimbursement_path, reimbursements_path ]
    pages.each do |path|
      get path
      assert_select ".reimbursement-account-warning.warning-status a[href='#{edit_profile_payout_destination_path}']",
        text: "Set up a reimbursement account"
    end

    users(:sam).create_payout_destination!(wallet: "paypal", identifier: "wallet@example.com", confirmed_at: Time.current)
    pages.each do |path|
      get path
      assert_response :success
      assert_select ".reimbursement-account-warning", count: 0
    end
  end

  test "request forms and submissions require login" do
    get new_reimbursement_url
    assert_redirected_to new_session_url(return_to: new_reimbursement_path)
    assert_no_difference "ReimbursementRequest.count" do
      submit_request
      assert_redirected_to new_session_url(return_to: new_reimbursement_path)
    end
  end

  test "a signed-in nonmember can submit without Yosemite details or a payout account" do
    log_in_as(users(:sam))
    get new_reimbursement_url
    assert_response :success
    assert_select "form[enctype='multipart/form-data']"
    assert_select "select[required] option[value='#{campgrounds(:upper_pines).id}']", text: "Upper Pines — Yosemite National Park"
    assert_select "input[type=file][multiple]:not([required])"
    assert_difference "ReimbursementRequest.count" do
      submit_request(user_id: users(:alex).id)
    end
    assert_redirected_to reimbursements_path
    record = users(:sam).reimbursement_requests.sole
    assert_equal BigDecimal("72.15"), record.fees_paid
    assert_equal campgrounds(:hidden_valley), record.campground
    assert_not record.receipts.attached?
  end

  test "Yosemite requires a registration number and receipt and accepts multiple images" do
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
    assert_select "a[href='#{new_reimbursement_path}']", text: "Request Campsite Reimbursement"
  end

  test "requests appear pending, paid, then denied with newest first in each group" do
    log_in_as(users(:sam))
    submit_request(registration_number: "FIRST", status: "paid")
    assert users(:sam).reimbursement_requests.sole.pending?
    submit_request(registration_number: "SECOND")
    submit_request(registration_number: "THIRD")
    submit_request(registration_number: "FOURTH")
    %w[FIFTH SIXTH].each do |number|
      submit_request(registration_number: number)
      users(:sam).reimbursement_requests.find_by!(registration_number: number).update!(status: :denied, denial_reason: "Duplicate reservation")
    end
    %w[THIRD FOURTH].each do |number|
      users(:sam).reimbursement_requests.find_by!(registration_number: number).paid!
    end

    get reimbursements_path
    assert_response :success
    assert_select "table[aria-label='Denied reimbursement requests'] button", text: "Show Denial Reason", count: 2
    assert_select "dialog .denial-reason", text: "Duplicate reservation", count: 2
    assert_select "dialog dd", text: "Not recorded", count: 2
    headings = css_select(".reimbursement-account h2, .reimbursement-request-group > h2")
    assert_equal [ "Reimbursement Account", "Pending", "Paid", "Denied" ], headings.map(&:text)
    assert_equal %w[SECOND FIRST FOURTH THIRD SIXTH FIFTH], css_select("tbody td[data-label='Registration #']").map(&:text)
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
    submit_request(registration_number: "PRIVATE", receipt_uploads: [ receipt ])
    other = users(:alex).reimbursement_requests.sole
    other_image = other.receipts_attachments.sole

    log_in_as(users(:sam))
    submit_request(registration_number: "EARLIER")
    submit_request(registration_number: "LATEST", receipt_uploads: [ receipt, receipt ])
    latest = users(:sam).reimbursement_requests.find_by!(registration_number: "LATEST")
    get reimbursements_path, params: { user_id: users(:alex).id, status: "pending" }
    assert_response :success
    assert_equal %w[LATEST EARLIER], css_select("tbody td[data-label='Registration #']").map(&:text)
    assert_select "tbody a", count: 2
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

  private

  def receipt
    Rack::Test::UploadedFile.new(Rails.root.join("public/icon.png"), "image/png")
  end

  def submit_request(overrides = {})
    fields = { campground_id: campgrounds(:hidden_valley).id, arrival_date: "2026-07-01",
      checkout_date: "2026-07-03", fees_paid: "72.15" }
    post reimbursements_url, params: { reimbursement_request: fields.merge(overrides) }
  end
end

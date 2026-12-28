require "test_helper"
require_relative "../../support/paypal_payout_test_helper"

class Admin::ReimbursementRequestsControllerTest < ActionDispatch::IntegrationTest
  include PaypalPayoutTestHelper

  test "campsite review corrections require both numbers and a receipt only for marked campgrounds" do
    marked = campgrounds(:hidden_valley)
    marked.update!(recreation_gov: true)
    unmarked = campgrounds(:upper_pines)
    unmarked.update!(recreation_gov: false)
    log_in_as(assign_role(users(:alex), :trip_admin))
    record = users(:sam).reimbursement_requests.create!(campground: unmarked, arrival_date: "2026-07-01",
      checkout_date: "2026-07-03", fees_paid: "42")
    path = admin_campsite_review_path(record)
    get edit_admin_campsite_review_path(record)
    assert_select "#reimbursement_request_campsite_number:not([required])"
    assert_select "#reimbursement_request_registration_number:not([required])"
    patch path, params: { version: record.review_version,
      reimbursement_request: { campground_id: marked.id, campsite_number: "   ", registration_number: " " } }
    assert_response :unprocessable_entity
    assert_select ".form-errors li", text: /Campsite number/
    assert_select ".form-errors li", text: /Registration number/
    assert_select ".form-errors li", text: /confirmation receipt/
    assert_select "#reimbursement_request_campsite_number[required]"
    assert_select "#reimbursement_request_registration_number[required]"
    assert_equal unmarked, record.reload.campground
    record.receipts.attach(io: File.open(Rails.root.join("public/icon.png")), filename: "proof.png")
    patch path, params: { version: record.reload.review_version,
      reimbursement_request: { campground_id: marked.id, campsite_number: "A2", registration_number: "R3" } }
    assert_redirected_to admin_campsite_reviews_path
    assert_equal marked, record.reload.campground
    patch path, params: { version: record.review_version,
      reimbursement_request: { campground_id: unmarked.id, campsite_number: "", registration_number: "" } }
    assert_redirected_to admin_campsite_reviews_path
    assert_nil record.reload.campsite_number
    assert_nil record.registration_number
  end

  test "all club expense statuses are read-only for finance and super admins, including receipts" do
    record = club_expense
    record.update!(paid_to: "Example Law Office")
    record.receipts.attach(io: File.open(Rails.root.join("public/icon.png")), filename: "receipt.png", content_type: "image/png")
    receipt = record.receipts_attachments.sole
    [ roles(:finance_admin), roles(:platform_admin) ].each do |role|
      users(:alex).roles = [ role ]
      log_in_as(users(:alex))
      ReimbursementRequest::STATUSES.each do |status|
        record.update!(status: status, denial_reason: ("Duplicate" if status == "denied"))
        get edit_admin_reimbursement_request_path(record)
        assert_response :success
        assert_select "h2", text: "View expense details"
        assert_select "a", text: "View Trip", count: 0
        assert_select ".finance-attribution", count: 0
        assert_select ".confirmation-preview img[src=?]", receipt_admin_reimbursement_request_path(record, receipt)
        assert_select ".confirmation-row, .confirmation-admins, [data-request-review-target=status], input[name^=review_changes]", count: 0
        assert_select ".reimbursement-details form, [name^=reimbursement_request], input[type=file]", count: 0
        assert_select "input[type=submit][value^=Save]", count: 0
        assert_select "button", text: "Deny Reimbursement", count: record.pending? ? 1 : 0
        [ record.user.full_name, "Example Law Office", "Cragmont Climbing: #{record.description}", "June 30, 2026", "$195.25", status.humanize ].each do |text|
          assert_select ".reimbursement-details dd", text: text
        end

        before = record.reload.attributes
        changes = { paid_to: "Other", description: "Edited", fees_paid: "1", expense_date: "2026-07-12",
          request_type: "campsite_registration", user_id: users(:alex).id, status: "paid", remove_receipt_ids: [ receipt.id ] }
        patch admin_reimbursement_request_path(record), params: { version: record.review_version,
          reimbursement_request: changes, review_changes: { user: "1" } }, as: :json
        assert_response :forbidden
        assert_not record.correct_details({ fees_paid: "1" }, { "user" => "1" }, users(:alex))
        assert_equal before, record.reload.attributes
        assert_equal receipt, record.receipts_attachments.sole
      end
    end
    record.update!(status: "pending")
    with_paypal_env { get admin_reimbursement_requests_path }
    assert_select "th", text: "Actions"
    assert_select "td[data-label=Type]", count: 0
    assert_select "td[data-label=Details] strong"
    assert_select "a", text: "View details to pay or record reimbursement"
    assert_select "small", text: /of 5 confirmed/, count: 0
    assert_select "a", text: "Add to trip", count: 0
    with_paypal_env { get edit_admin_reimbursement_request_path(record) }
    assert_select "small", text: "A confirmed reimbursement account is required for automated payouts."
    assert_no_difference "Campsite.count" do
      get new_admin_reimbursement_request_campsite_path(record)
      assert_redirected_to admin_campsite_reviews_path
      post admin_reimbursement_request_campsite_path(record), params: { version: record.review_version, campsite: { trip_id: trips(:yosemite).id } }
      assert_redirected_to admin_campsite_reviews_path
    end
  end

  test "finance previews use the whole description with a separate heading only for a saved payee" do
    log_in_as(assign_role(users(:alex), :finance_admin))
    record = club_expense
    path = admin_reimbursement_requests_path
    get path
    assert_select "td.expense-description", text: "Legal fees" do
      assert_select "strong", text: "Legal fees"
      assert_select "strong + *", count: 0
    end
    full = "Firewood for the social. The receipt also shows the discount."
    record.update!(paid_to: "Summit Market", description: full)
    get path
    assert_select "td.expense-description strong", text: "Summit Market"
    assert_select "td.expense-description .club-expense-summary strong + div", text: full
    assert_select "td.expense-description", text: /Paid to/, count: 0
    get edit_admin_reimbursement_request_path(record)
    assert_select ".requester-description dd", text: "Cragmont Climbing: #{full}"

    long = "Food and supplies for the club dinner including snacks and drinks for all the volunteers and trip participants"
    record.update!(paid_to: nil, description: long)
    get path
    assert_select "td.expense-description .club-expense-summary strong", text: long
    assert_select "td.expense-description strong + *", count: 0
    assert_equal long, record.reload.description
  end

  test "only finance can see expense details or deny a current request and its owner can read the reason" do
    record = club_expense
    actor = users(:alex)
    actor.roles = [ roles(:trip_admin) ]
    log_in_as(actor)
    denial = deny_admin_reimbursement_request_path(record)
    params = { version: record.review_version, denial_reason: "Already included in the invoice." }
    get edit_admin_reimbursement_request_path(record)
    assert_redirected_to root_path
    patch denial, params: params, as: :json
    assert_response :forbidden
    get review_payout_admin_reimbursement_request_path(record), as: :json
    assert_response :forbidden
    post send_payout_admin_reimbursement_request_path(record), as: :json
    assert_response :forbidden
    assign_role(actor, :finance_admin)
    record.update!(description: "Legal fees for waiver review")
    patch denial, params: params
    assert record.reload.pending?
    patch denial, params: params.merge(version: record.review_version, reimbursement_request: { description: "Edited", fees_paid: "3" })
    assert record.reload.denied?
    assert_equal [ "Legal fees for waiver review", 19525 ], [ record.description, record.registration_fee_cents ]
    assert_equal actor, record.denied_by
    get edit_admin_reimbursement_request_path(record)
    assert_select ".confirmation-row, .confirmation-admins", count: 0
    assert_select ".reimbursement-details dd", text: "Cragmont Climbing: #{record.description}"
    assert_select "input[type=submit]", count: 0
    log_in_as(record.user)
    get reimbursements_path(status: "denied")
    assert_select "strong", text: record.description
    assert_select "dialog .denial-reason", text: params[:denial_reason]
    assert_select "dialog dt", text: "Denied by", count: 0
  end

  test "finance admins see pending by default and can filter across users" do
    assign_role(users(:sam), "finance_admin")
    log_in_as(users(:sam))
    get admin_trips_path
    assert_select ".admin-nav a[href='#{admin_reimbursement_requests_path}']", text: "Reimbursement Requests"

    get admin_reimbursement_requests_path
    description = "Members and trip participants have submitted these requests to be reimbursed for campsite fees or other club expenses."
    assert_select ".panel-header h2 + p", text: description, count: 1
    assert_select "p", text: "No pending reimbursement requests."
    assert_select ".panel-header p", count: 1
    assert_select "select#status + output[for=status]", text: "0 requests"
    pending = submission("pending")
    pending.update!(field_confirmations: pending.review_fields.index_with { users(:sam).id })
    paid = submission("paid", users(:alex))
    denied = submission("denied")
    get admin_reimbursement_requests_path
    assert_select "select#status option[selected][value=pending]"
    assert_select "select#status + output", text: "1 request"
    assert_equal %w[Pending Paid Denied Withdrawn All], css_select("select#status option").map(&:text)
    assert_rows [ pending ]
    assert_select "td", text: "Sam Lee"
    assert_equal [ "Requested by", "Submitted", "Details", "Date", "Amount paid", "Status", "Actions" ], css_select("th[scope=col]").map(&:text)
    assert_select "td[data-label=Type]", count: 0
    assert_select "td[data-label='Campground']", text: "Hidden Valley" do
      assert_select "strong", text: "Hidden Valley"
      assert_select "strong + *", count: 0
    end
    assert_select "td", text: "$45.25"
    { "paid" => [ paid ], "denied" => [ denied ], "all" => [ denied, paid, pending ],
      "unknown" => [ pending ] }.each do |status, rows|
      get admin_reimbursement_requests_path(status: status)
      assert_select ".panel-header h2 + p", text: description, count: 1
      assert_select "select#status + output", text: rows.size == 1 ? "1 request" : "3 requests"
      assert_rows rows
    end
  end

  test "withdrawn and denied request badges use the danger tone on the finance list" do
    log_in_as(assign_role(users(:alex), :finance_admin))
    tones = { "pending" => "warning", "paid" => "success", "denied" => "danger", "withdrawn" => "danger" }
    tones.each_key { |status| submission(status) }
    get admin_reimbursement_requests_path(status: "all")
    tones.each do |status, tone|
      assert_select "td[data-label=Status] .status.#{tone}-status", text: status.humanize, count: 1
    end
  end

  test "the admin list shortens Pacific submission dates and keeps expense and arrival calendar dates intact" do
    log_in_as(assign_role(users(:alex), :finance_admin))
    expense = club_expense
    expense.update!(created_at: Time.utc(2026, 7, 5, 6, 59), expense_date: "2026-07-04")
    campsite = submission("paid")
    campsite.update!(created_at: Time.utc(2027, 1, 1, 7, 30), arrival_date: "2027-01-02", checkout_date: "2027-01-04", campsite_number: "007A")
    get admin_reimbursement_requests_path(status: "all")
    assert_select "#reimbursement_request_#{expense.id}" do
      assert_select "td[data-label='Submitted'] time[datetime='2026-07-04']", text: "7/4/26"
      assert_select "td[data-label='Expense date'] time[datetime='2026-07-04']", text: "7/4/26"
    end
    assert_select "#reimbursement_request_#{campsite.id}" do
      assert_select "td[data-label='Submitted'] time[datetime='2026-12-31']", text: "12/31/26"
      assert_select "td[data-label='Reservation'] time[datetime='2027-01-02']", text: "Arrival: 1/2/27"
      assert_select "td[data-label=Campground] strong", text: "Hidden Valley"
      assert_select "td[data-label=Campground] strong + div", text: "Campsite #007A"
      assert_select "td", text: /Joshua Tree National Park/, count: 0
    end
    get edit_admin_reimbursement_request_path(campsite)
    assert_select ".reimbursement-details dd", text: "Joshua Tree National Park"
  end

  test "campsite identifiers have one label in finance rows regardless of saved prefix" do
    log_in_as(assign_role(users(:alex), :finance_admin))
    record = submission("pending")
    [ "007B", "#007B", "Campsite #007B", "campsite 007B" ].each do |identifier|
      record.update!(campsite_number: identifier, field_confirmations: record.review_fields.index_with { users(:alex).id })
      get admin_reimbursement_requests_path
      assert_select "td[data-label=Campground] strong + div", text: "Campsite #007B"
      assert_equal identifier, record.reload.campsite_number
    end
  end

  test "pagination counts filtered results and preserves the filter" do
    users(:alex).roles = [ roles(:platform_admin) ]
    log_in_as(users(:alex))
    submission("pending")
    records = Array.new(50) { submission("paid") }
    get admin_reimbursement_requests_path(status: "paid")
    assert_rows records.reverse
    assert_select "nav.pagination", count: 0

    records << submission("paid")
    get admin_reimbursement_requests_path(status: "paid")
    assert_rows records.reverse.take(50)
    assert_select "select#status + output", text: "51 requests"
    assert_select ".pagination-summary", text: "Page 1 of 2"
    assert_select "a[href='#{admin_reimbursement_requests_path(status: "paid", page: 2)}']", text: "Next"
    get admin_reimbursement_requests_path(status: "paid", page: 2)
    assert_rows [ records.first ]
    assert_select "select#status + output", text: "51 requests"
    assert_select ".request-status-links a[aria-current=page] + span", text: "51 requests"
    assert_select "a[href='#{admin_reimbursement_requests_path(status: "paid", page: 1)}']", text: "Previous"
    assert_select "nav.pagination a", text: "Next", count: 0
  end

  test "every PDF on a club expense is embedded only on authorized expense details" do
    record = club_expense
    2.times do |index|
      pdf = Prawn::Document.new { |doc| doc.text "Dinner receipt #{index + 1}" }
      record.receipts.attach(io: StringIO.new(pdf.render), filename: "receipt-#{index}.pdf", content_type: "application/pdf")
    end
    paths = record.reload.receipts_attachments.map { |receipt| receipt_admin_reimbursement_request_path(record, receipt) }
    details = edit_admin_reimbursement_request_path(record)
    [ details, *paths ].each do |path|
      get path
      assert_redirected_to new_session_path
    end
    log_in_as(assign_role(users(:alex), :trip_admin))
    [ details, *paths ].each do |path|
      get path
      assert_redirected_to root_path
    end

    assign_role(users(:alex), :finance_admin)
    get admin_reimbursement_requests_path
    assert_select "iframe", count: 0
    get details
    assert_response :success
    assert_equal paths, css_select(".expense-receipts iframe").map { |frame| frame["src"].split("#").first }
    assert_select ".reimbursement-details form, .confirmation-layout img", count: 0
    paths.each_with_index do |path, index|
      label = "Receipt #{index + 1}"
      assert_select "iframe[src^=?][title=?]", path, "#{label} (PDF)"
      assert_select "a[href=?][aria-label=?][target=_blank][rel~=noopener][rel~=noreferrer]", path, "Open PDF for #{label} in a new tab", text: "Open PDF"
    end
  end

  test "only finance and super admins may view all requests and their receipts" do
    record = submission("pending", users(:alex))
    File.open(Rails.root.join("public/icon.png")) do |file|
      record.receipts.attach(io: file, filename: "receipt.png", content_type: "image/png")
    end
    record.update!(field_confirmations: record.review_fields.index_with { users(:alex).id })
    path = receipt_admin_reimbursement_request_path(record, record.receipts_attachments.sole)
    get admin_reimbursement_requests_path
    assert_redirected_to new_session_path
    log_in_as(users(:sam))
    get admin_reimbursement_requests_path
    assert_redirected_to root_path
    assign_role(users(:sam), "trip_admin")
    get admin_reimbursement_requests_path
    assert_redirected_to root_path
    get path
    assert_redirected_to root_path

    assign_role(users(:sam), "finance_admin")
    get admin_reimbursement_requests_path
    assert_select "thead th", count: 7
    assert_select "thead th", text: /Checkout|Registration #|Receipts/, count: 0
    assert_select "tbody td", count: 7
    assert_select "img[src='#{path}']", count: 0
    get edit_admin_reimbursement_request_path(record)
    assert_select ".confirmation-preview img[src='#{path}']"
    get path
    assert_response :success
    assert_equal "image/png", response.media_type
    assert_includes response.headers["Cache-Control"], "no-store"
    get receipt_admin_reimbursement_request_path(submission("paid"), record.receipts_attachments.sole)
    assert_response :not_found
  end

  test "only campsite reviewers can confirm valid fields on pending requests" do
    record = submission("pending", users(:alex))
    path = admin_campsite_review_path(record)
    original = record.review_version
    log_in_as(users(:sam))
    assign_role(users(:sam), "finance_admin")
    patch path, params: { version: original, review_changes: { user: "1" } }, as: :json
    assert_response :forbidden
    assert_empty record.reload.field_confirmations
    assign_role(users(:sam), "trip_admin")
    patch path, params: { version: original, review_changes: { user: "1", status: "1", location: "1" } }
    assert_redirected_to admin_campsite_reviews_path
    assert_equal({ "user" => users(:sam).id }, record.reload.field_confirmations)
    patch path, params: { version: original, review_changes: { user: "0" } }
    assert_equal [ "user" ], record.reload.field_confirmations.keys
    record.update!(status: "denied", denial_reason: "Duplicate reservation")
    patch path, params: { version: record.review_version, review_changes: { campground: "1" } }
    assert_equal [ "user" ], record.reload.field_confirmations.keys
  end

  test "the list prompts for confirmation only until the seven saved checks are complete or after a member edit" do
    reviewer = assign_role(users(:alex), :trip_admin)
    record = submission("pending")
    log_in_as(reviewer)
    checks = record.review_fields.index_with { "1" }
    path = admin_campsite_review_path(record)
    row = "#reimbursement_request_#{record.id}"

    patch path, params: { version: record.review_version, review_changes: checks.except("user") }
    follow_redirect!
    assert_select "#{row} a", text: "Confirm Campsite Details"
    assert_select "#{row} small", text: "6 of 7 confirmed"
    patch path, params: { version: record.reload.review_version, review_changes: { user: "1" } }
    follow_redirect!
    assert_select "#{row} a", text: "View details", count: 1
    assert_select "#{row} a", text: "Confirm Campsite Details", count: 0
    assert_select "#{row} button", text: "Record manual reimbursement", count: 0
    get edit_admin_campsite_review_path(record)
    assert_select ".confirmation-row input[type=checkbox][checked]:not([disabled])", count: 7
    assert_select "#reimbursement_request_fees_paid:not([disabled])"

    log_in_as(record.user)
    patch reimbursement_path(record), params: { version: record.reload.review_version, reimbursement_request: { fees_paid: "47.10" } }
    assert_redirected_to reimbursements_path
    assert_empty record.reload.confirmed_fields
    log_in_as(reviewer)
    get admin_campsite_reviews_path
    assert_select "#{row} a", text: "Confirm Campsite Details"
    assert_select "#{row} a", text: "View details", count: 0
    assert_select "#{row} button", text: "Record manual reimbursement", count: 0
  end

  test "corrections preserve ownership and confirmations and reject stale reviews" do
    assign_role(users(:sam), "trip_admin")
    log_in_as(users(:sam))
    record = submission("pending", users(:alex))
    record.update!(field_confirmations: ReimbursementRequest::REVIEW_FIELDS.index_with { users(:sam).id })
    original = record.review_version
    path = admin_campsite_review_path(record, status: "all", page: 2)
    patch path, params: { version: original, reimbursement_request: {
      fees_paid: "52.19", registration_number: "0012", user_id: users(:sam).id, status: "paid"
    } }
    assert_redirected_to admin_campsite_reviews_path(status: "all", page: 2)
    assert_equal users(:alex), record.reload.user
    assert record.pending?
    assert_equal "0012", record.registration_number
    assert_equal BigDecimal("52.19"), record.fees_paid
    assert record.confirmed?
    patch path, params: { version: original, reimbursement_request: { fees_paid: "80" } }
    assert_equal BigDecimal("52.19"), record.reload.fees_paid
    patch path, params: { version: record.review_version, review_changes: { user: "0" }, reimbursement_request: { fees_paid: "-2" } }
    assert_response :unprocessable_entity
    assert_select ".form-errors"
    assert_select "#confirm_user[checked]", count: 0
    assert record.reload.field_confirmations.key?("user")
    pending_version = record.review_version
    record.update!(status: "paid")
    patch path, params: { version: pending_version, reimbursement_request: { fees_paid: "80" } }
    assert_equal BigDecimal("52.19"), record.reload.fees_paid
    patch path, params: { version: record.review_version, reimbursement_request: { fees_paid: "80" } }
    assert_equal BigDecimal("80"), record.reload.fees_paid
    assert record.paid?
  end

  test "denial requires finance access, a current review and a nonblank reason" do
    record = submission("pending")
    path = deny_admin_reimbursement_request_path(record, status: "all", page: 2)
    original = record.review_version
    log_in_as(users(:sam))
    assign_role(users(:sam), "trip_admin")
    patch path, params: { version: original, denial_reason: "Duplicate" }, as: :json
    assert_response :forbidden
    assert record.reload.pending?
    assign_role(users(:sam), "finance_admin")
    patch path, params: { version: original, denial_reason: "   " }
    assert_response :unprocessable_entity
    assert_select "dialog .form-errors", text: /Denial reason/
    assert record.reload.pending?
    record.update!(fees_paid: "99.00")
    patch path, params: { version: original, denial_reason: "Duplicate" }
    assert record.reload.pending?
    denied_at = Time.utc(2026, 12, 12, 2)
    travel_to denied_at do
      patch path, params: { version: record.review_version, denial_reason: "  Duplicate  ", denied_by_id: users(:alex).id, denied_at: "2000-01-01" }
    end
    assert_redirected_to admin_reimbursement_requests_path(status: "all", page: 2)
    assert record.reload.denied?
    patch path, params: { version: record.review_version, denial_reason: "Replacement" }
    assert_equal "Duplicate", record.reload.denial_reason
    assert_equal users(:sam), record.denied_by
    assert_equal denied_at, record.denied_at
    other = submission("denied")
    get admin_reimbursement_requests_path(status: "denied")
    assert_select ".confirmation-actions a", text: "View details", count: 2
    assert_select ".denial-reason, .confirmation-actions button", count: 0
    get edit_admin_reimbursement_request_path(other)
    assert_select ".reimbursement-details dd", text: "Not recorded", count: 2
    assert_select ".denial-reason", text: other.denial_reason
    get edit_admin_reimbursement_request_path(record)
    assert_select ".reimbursement-details dd", text: users(:sam).full_name
    assert_select ".reimbursement-details dd", text: "December 11, 2026"
    assert_select ".denial-reason", text: "Duplicate"
    assert_select "button", text: "Deny Reimbursement", count: 0
  end

  private

  def club_expense
    users(:sam).reimbursement_requests.create!(request_type: "club_expense", expense_date: "2026-06-30",
      description: "Legal fees", fees_paid: "195.25")
  end

  def submission(status, user = users(:sam))
    user.reimbursement_requests.create!(campground: campgrounds(:hidden_valley), status: status,
      denial_reason: ("Duplicate reservation" if status == "denied"), arrival_date: "2026-07-01", checkout_date: "2026-07-03", fees_paid: "45.25")
  end

  def assert_rows(records)
    assert_response :success
    assert_equal records.map { |record| "reimbursement_request_#{record.id}" }, css_select("tbody tr").map { |row| row["id"] }
  end
end

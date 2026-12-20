require "test_helper"

class Admin::ReimbursementRequestsControllerTest < ActionDispatch::IntegrationTest
  test "finance admins see pending by default and can filter across users" do
    assign_role(users(:sam), "finance_admin")
    log_in_as(users(:sam))
    get admin_finances_path
    assert_select ".finance-action-list a[href='#{admin_reimbursement_requests_path}']", text: "Reimbursement Requests"

    get admin_reimbursement_requests_path
    assert_select "p", text: "No pending reimbursement requests."
    pending = submission("pending")
    paid = submission("paid", users(:alex))
    denied = submission("denied")
    get admin_reimbursement_requests_path
    assert_select "select#status option[selected][value=pending]"
    assert_equal %w[Pending Paid Denied All], css_select("select#status option").map(&:text)
    assert_rows [ pending ]
    assert_select "td", text: "Sam Lee"
    assert_select "th", text: "Campsite #"
    assert_select "td[data-label='Campsite #']", text: "—"
    assert_select "td", text: "$45.25"
    { "paid" => [ paid ], "denied" => [ denied ], "all" => [ denied, paid, pending ],
      "unknown" => [ pending ] }.each do |status, rows|
      get admin_reimbursement_requests_path(status: status)
      assert_rows rows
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
    assert_select ".pagination-summary", text: "Page 1 of 2"
    assert_select "a[href='#{admin_reimbursement_requests_path(status: "paid", page: 2)}']", text: "Next"
    get admin_reimbursement_requests_path(status: "paid", page: 2)
    assert_rows [ records.first ]
    assert_select "a[href='#{admin_reimbursement_requests_path(status: "paid", page: 1)}']", text: "Previous"
    assert_select "nav.pagination a", text: "Next", count: 0
  end

  test "only finance and super admins may view all requests and their receipts" do
    record = submission("pending", users(:alex))
    File.open(Rails.root.join("public/icon.png")) do |file|
      record.receipts.attach(io: file, filename: "receipt.png", content_type: "image/png")
    end
    path = receipt_admin_reimbursement_request_path(record, record.receipts_attachments.sole)
    get admin_reimbursement_requests_path
    assert_redirected_to new_session_path
    log_in_as(users(:sam))
    get admin_reimbursement_requests_path
    assert_redirected_to root_path
    assign_role(users(:sam), "trip_admin")
    get admin_finances_path
    assert_select "a[href='#{admin_reimbursement_requests_path}']", count: 0
    get admin_reimbursement_requests_path
    assert_redirected_to root_path
    get path
    assert_redirected_to root_path

    assign_role(users(:sam), "finance_admin")
    get admin_reimbursement_requests_path
    assert_select "thead th", count: 8
    assert_select "thead th", text: /Checkout|Registration #|Receipts/, count: 0
    assert_select "tbody td", count: 8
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

  test "only finance reviewers can confirm valid fields on pending requests" do
    record = submission("pending", users(:alex))
    path = admin_reimbursement_request_path(record)
    original = record.review_version
    log_in_as(users(:sam))
    assign_role(users(:sam), "trip_admin")
    patch path, params: { version: original, review_changes: { user: "1" } }, as: :json
    assert_response :forbidden
    assert_empty record.reload.field_confirmations
    assign_role(users(:sam), "finance_admin")
    patch path, params: { version: original, review_changes: { user: "1", status: "1", location: "1" } }
    assert_redirected_to admin_reimbursement_requests_path
    assert_equal({ "user" => users(:sam).id }, record.reload.field_confirmations)
    patch path, params: { version: original, review_changes: { user: "0" } }
    assert_equal [ "user" ], record.reload.field_confirmations.keys
    record.update!(status: "denied", denial_reason: "Duplicate reservation")
    patch path, params: { version: record.review_version, review_changes: { campground: "1" } }
    assert_equal [ "user" ], record.reload.field_confirmations.keys
  end

  test "corrections preserve ownership and confirmations and reject stale reviews" do
    assign_role(users(:sam), "finance_admin")
    log_in_as(users(:sam))
    record = submission("pending", users(:alex))
    record.update!(field_confirmations: ReimbursementRequest::REVIEW_FIELDS.index_with { users(:sam).id })
    original = record.review_version
    path = admin_reimbursement_request_path(record, status: "all", page: 2)
    patch path, params: { version: original, reimbursement_request: {
      fees_paid: "52.19", registration_number: "0012", user_id: users(:sam).id, status: "paid"
    } }
    assert_redirected_to admin_reimbursement_requests_path(status: "all", page: 2)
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
    assert_select "#reimbursement_request_#{record.id} dialog dd", text: users(:sam).full_name
    assert_select "#reimbursement_request_#{record.id} dialog dd", text: "December 11, 2026"
    assert_select "#reimbursement_request_#{other.id} dialog dd", text: "Not recorded", count: 2
    assert_select "#reimbursement_request_#{record.id} dialog .denial-reason", text: "Duplicate"
    assert_select "#reimbursement_request_#{other.id} dialog .denial-reason", text: other.denial_reason
    get edit_admin_reimbursement_request_path(record)
    assert_select "button", text: "Deny Reimbursement", count: 0
  end

  private

  def submission(status, user = users(:sam))
    user.reimbursement_requests.create!(campground: campgrounds(:hidden_valley), status: status,
      denial_reason: ("Duplicate reservation" if status == "denied"), arrival_date: "2026-07-01", checkout_date: "2026-07-03", fees_paid: "45.25")
  end

  def assert_rows(records)
    assert_response :success
    assert_equal records.map { |record| "reimbursement_request_#{record.id}" }, css_select("tbody tr").map { |row| row["id"] }
  end
end

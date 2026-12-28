require "test_helper"

class CancellationFeeRequestsTest < ActionDispatch::IntegrationTest
  setup do
    @holder = users(:alex)
    @site = campsites(:yosemite_b)
    @site.update!(registered_by: @holder)
    @record = CampsiteCancellation.create!(campsite: @site, holder: @holder, requested_by: users(:sam),
      reimbursed_cents: 0, estimated_cents: 0, confirmed_at: Time.current)
    @path = new_reimbursement_path(request_type: "cancellation_fee", campsite_cancellation_id: @record.id)
    @fields = { request_type: "cancellation_fee", campsite_cancellation_id: @record.id, fees_paid: "12.50" }
  end

  test "immediate and later requests lead to one editable expense for Finance" do
    get campsite_cancellation_path(token: @record.generate_token_for(:holder))
    assert_select "a[href=?]", @path
    get @path
    assert_redirected_to new_session_path(return_to: @path)
    log_in_as(@holder)
    [ reimbursements_path, new_reimbursement_path ].each do |path|
      get path
      assert_select "a[href=?]", @path
    end
    get @path
    assert_select "input#reimbursement_request_fees_paid" do |inputs|
      assert_equal 10, inputs.first["value"].to_d
    end
    assert_difference "ReimbursementRequest.count", 1 do
      2.times { post reimbursements_path, params: { reimbursement_request: @fields } }
    end
    claim = @record.reload.fee_request
    assert_equal @site, claim.canceled_campsite
    assert_equal 12.50, claim.fees_paid
    assert_includes ReimbursementRequest.finance_pending, claim
    get reimbursements_path
    assert_select "a[href=?]", @path, count: 0
    assert_includes response.body, "Campsite cancellation fee"
    get campsite_cancellation_path(token: @record.generate_token_for(:holder))
    assert_includes response.body, "Cancellation fee reimbursement: Pending"
    claim.update!(status: "withdrawn")
    get reimbursements_path
    assert_select "a[href=?]", @path
  end

  test "member fee details show the reservation in separate rows on the page and in the dialog" do
    @site.update_column(:registration_number, "R-12345")
    log_in_as(@holder)
    post reimbursements_path, params: { reimbursement_request: @fields }
    claim = @record.reload.fee_request
    [ {}, { "Turbo-Frame" => "reimbursement_detail" } ].each do |headers|
      get reimbursement_path(claim), headers: headers
      rows = css_select("dl.reimbursement-details > div").to_h { |row| [ row.at_css("dt").text.strip, row.at_css("dd").text.strip ] }
      assert_equal [ "Status", "Amount paid", "Expense date" ], rows.keys.first(3)
      assert_equal [ "Reservation #", "Request submitted", "Receipts" ], rows.keys.last(3)
      assert_equal claim.expense_date.to_fs(:long), rows["Expense date"]
      assert_equal PacificTime.date(claim.created_at).to_fs(:long), rows["Request submitted"]
      assert_equal "$12.50", rows["Amount paid"]
      assert_select "dl.reimbursement-details dd a[href=?]", CampsiteCancellation::RESERVATIONS_URL, text: "Recreation.gov"
      assert_equal "Campsite cancellation fee", rows["Description"]
      assert_equal @site.campground.name, rows["Campground"]
      assert_equal @site.site_number, rows["Campsite number"]
      assert_equal @site.arrival_date.to_fs(:long), rows["Arrival"]
      assert_equal @site.checkout_date.to_fs(:long), rows["Checkout"]
      assert_equal "R-12345", rows["Reservation #"]
    end
  end

  test "cancellation details distinguish both denials and never reveal another requester's reason" do
    log_in_as(@holder)
    post reimbursements_path, params: { reimbursement_request: @fields }
    claim = @record.reload.fee_request
    path = my_campsites_path(campsite_filter: "cancellations")
    get path
    assert_select ".campsite-details-dialog .denial-reason", count: 0
    claim.update!(status: :denied, denial_reason: "The fee was waived.")
    request = @holder.reimbursement_requests.create!(campsite: @site, campground: @site.campground,
      registration_number: "RES-013", receipts: [ { io: File.open(Rails.root.join("public/icon.png")), filename: "reservation.png" } ],
      campsite_number: @site.site_number, fees_paid: "51.00", arrival_date: @site.arrival_date, checkout_date: @site.checkout_date,
      status: :denied, denial_reason: "The receipt is incomplete.")
    get path
    assert_select ".campsite-details-dialog" do
      assert_select "dt", "Denial reason"
      assert_select "dt", "Cancellation fee request denied"
      assert_select ".denial-reason", "The receipt is incomplete."
      assert_select ".denial-reason", "The fee was waived."
    end
    request.update_column(:user_id, users(:sam).id)
    get path
    refute_includes response.body, "The receipt is incomplete."
    assert_select ".campsite-details-dialog .denial-reason", "The fee was waived."
    claim.update_column(:user_id, users(:sam).id)
    get path
    refute_includes response.body, "The fee was waived."
    assert_select ".campsite-details-dialog .denial-reason", count: 0
  end

  test "cancellation guidance offers one eligible request or the holder's existing pending request" do
    log_in_as(@holder)
    path = my_campsites_path(campsite_filter: "cancellations")
    get path
    assert_select ".campsite-fee-guidance a[href=?]", @path, text: "Request cancellation fee"
    post reimbursements_path, params: { reimbursement_request: @fields }
    claim = @record.reload.fee_request
    %w[all cancellations].each do |filter|
      get my_campsites_path(campsite_filter: filter)
      assert_select "a[href=?]", @path, count: 0
      assert_select ".campsite-fee-guidance" do
        assert_select "p", "You’ve already requested $12.50. Payment to you is pending."
        assert_select "a[href=?][data-turbo-frame='_top']", reimbursement_path(claim), text: "View reimbursement request"
        assert_select "a[href=?]", edit_profile_payout_destination_path, text: "Set up a reimbursement account"
      end
    end
    @holder.create_payout_destination!(wallet: "venmo", identifier: "test-climber", confirmed_at: Time.current)
    get path
    assert_select ".campsite-fee-guidance a", count: 1, text: "View reimbursement request"
    assert_select ".campsite-fee-guidance a[href=?]", edit_profile_payout_destination_path, count: 0
    claim.update_column(:user_id, users(:sam).id)
    get path
    assert_select ".campsite-fee-guidance", count: 0
    refute_includes response.body, "$12.50"
    claim.update!(status: :withdrawn)
    get path
    assert_select ".campsite-fee-guidance a[href=?]", @path, text: "Request cancellation fee"
  end

  test "only the holder sees a paid cancellation fee and the completed amount takes precedence" do
    log_in_as(@holder)
    post reimbursements_path, params: { reimbursement_request: @fields }
    claim = @record.reload.fee_request
    path = my_campsites_path(campsite_filter: "cancellations")
    %w[all cancellations].each do |filter|
      get my_campsites_path(campsite_filter: filter)
      assert_select ".campsite-cancellation-status a[href=?]", reimbursement_path(claim), text: "Cancellation fee: Pending"
    end
    assert_select ".campsite-details-dialog dt", text: /Cancellation fee paid/, count: 0
    claim.update!(status: :paid)
    get path
    assert_select ".campsite-cancellation-status a[href=?]", reimbursement_path(claim), text: "Cancellation fee paid: $12.50"
    assert_select ".campsite-details-dialog dt", "Cancellation fee paid to #{@holder.full_name}"
    assert_select ".campsite-details-dialog dd", "$12.50"
    attempt = claim.create_campsite_reimbursement!.attempts.create!(source: "paypal", recipient: @holder, recipient_name: "Alex Climber",
      status: "succeeded", method: "venmo", amount_cents: 1175, completed_at: Time.current,
      expense_date: claim.expense_date, expense_description: claim.description)
    get path
    assert_select ".campsite-cancellation-status a", "Cancellation fee paid: $11.75"
    assert_select ".campsite-details-dialog dt", "Cancellation fee paid to Alex Climber"
    assert_select ".campsite-details-dialog dd", "$11.75"
    refute_includes response.body, "$12.50"
    attempt.update_column(:recipient_id, users(:sam).id)
    get path
    refute_includes response.body, "Alex Climber"
    refute_includes response.body, "$11.75"
    refute_includes response.body, "$12.50"
    attempt.update!(recipient: @holder, status: "returned")
    get path
    refute_includes response.body, "Cancellation fee paid"
    refute_includes response.body, "$11.75"
  end

  test "Finance can follow the fee back to the canceled campsite" do
    log_in_as(@holder)
    post reimbursements_path, params: { reimbursement_request: @fields }
    log_in_as(assign_role(users(:sam), :finance_admin))
    get edit_admin_reimbursement_request_path(@record.reload.fee_request)
    assert_select ".requester-description dd", text: /Cragmont Climbing: Campsite cancellation fee – #{Regexp.escape(@site.campground.name)} campsite .* \/ .* - .*/
    assert_select ".admin-expense-details dt", text: "Description", count: 1
    assert_select "a[href=?]", admin_campsite_cancellations_path(anchor: "campsite_cancellation_#{@record.id}"), text: @record.fee_label
    get admin_campsite_cancellations_path
    assert_select "tr#campsite_cancellation_#{@record.id}"
  end

  test "trip details distinguish unclaimed, pending and paid cancellation fees" do
    log_in_as(assign_role(users(:sam), :finance_admin))
    selector = "#admin-campsite-#{@site.id} .campsite-fee-summary"
    get admin_trip_path(@site.trip)
    assert_select "#{selector} p", text: /Cancellation fee:\s+Not requested/
    log_in_as(@holder)
    post reimbursements_path, params: { reimbursement_request: @fields }
    claim = @record.reload.fee_request
    log_in_as(users(:sam))
    get admin_trip_path(@site.trip)
    assert_select "#{selector} a[href=?]", edit_admin_reimbursement_request_path(claim), text: "Awaiting payment · $12.50"
    claim.update!(status: :paid)
    get admin_trip_path(@site.trip)
    assert_select "#{selector} a", text: "Paid · $12.50"
  end

  test "only the unreimbursed holder with confirmed cancellation can claim" do
    log_in_as(users(:sam))
    assert_no_difference "ReimbursementRequest.count" do
      post reimbursements_path, params: { reimbursement_request: @fields }
      assert_response :not_found
      log_in_as(@holder)
      @record.update!(confirmed_at: nil)
      post reimbursements_path, params: { reimbursement_request: @fields }
      assert_response :not_found
      @record.update!(confirmed_at: Time.current, reimbursed_cents: 5000)
      post reimbursements_path, params: { reimbursement_request: @fields }
      assert_response :not_found
    end
  end
end

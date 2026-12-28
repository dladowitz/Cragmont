require "test_helper"

class Admin::ReimbursementNotificationsControllerTest < ActionDispatch::IntegrationTest
  include ActionMailer::TestHelper
  include ActiveJob::TestHelper

  setup do
    @admin = assign_role(users(:alex), :platform_admin)
    @member = users(:sam)
    @trip = reviewer("Trip", :trip_admin)
    @site = reviewer("Site", :super_admin)
    @finance = reviewer("Finance", :finance_admin)
    @club_path = admin_campsite_review_notifications_path
    @finance_path = admin_finance_reimbursement_notifications_path
  end

  test "cancellation notifications are separate and limited to cancellation admins" do
    path = admin_campsite_cancellation_notifications_path
    log_in_as(@site)
    get admin_campsite_cancellations_path
    assert_select "a[href=?]", path, text: "Notify admins"
    get path
    assert_response :success
    assert_select "legend", text: "Who should get an email when a reservation holder confirms a campsite cancellation?"
    assert_select "input[type=checkbox][checked]", count: 0
    patch path, params: { user_ids: [ @trip.id ] }
    assert_response :unprocessable_entity
    patch path, params: { user_ids: [ @admin.id, @finance.id, @site.id ] }
    assert_redirected_to admin_campsite_cancellations_path
    assert_equal 3, ReimbursementSubscription.campsite_cancellation.count
    assert_empty ReimbursementSubscription.campsite_review
    assert_empty ReimbursementSubscription.finance
    log_in_as(@trip)
    patch path, params: { user_ids: [ "" ], inbox: "campsite_review" }, as: :json
    assert_response :forbidden
  end

  test "each settings page shows its own question and all assigned roles for eligible reviewers" do
    @trip.roles << roles(:finance_admin)
    log_in_as(@admin)
    get @club_path
    assert_select ".reimbursement-notifications .panel-header h2", text: "Campsite Review · Notify Admins", count: 1
    assert_select ".reimbursement-notifications .panel-header p", count: 0
    assert_select "legend", text: "Who should get an email when a new campsite needs review?"
    assert_select "label span", text: "#{@trip.full_name} (Finance Admin, Trip Admin)", count: 1
    assert_select "label span", text: "#{@site.full_name} (Site Admin)"
    assert_select "label span", text: "#{@admin.full_name} (Super Admin, Site Admin)"
    assert_not_includes response.body, "Site Admins, Trip Admins and Super Admins"
    assert_not_includes response.body, "Leave everyone unchecked"
    get @finance_path
    assert_not_includes response.body, "Leave everyone unchecked"
    assert_not_includes response.body, "Finance Admins and Super Admins can receive"
    assert_select ".reimbursement-notifications .panel-header h2", text: "Reimbursement Requests · Notify Admins", count: 1
    assert_select "legend", text: "Who should get an email when a new request is ready for Finance?"
    assert_select "label span", text: "#{@trip.full_name} (Finance Admin, Trip Admin)", count: 1
    assert_select "label span", text: "#{@finance.full_name} (Finance Admin)"
    assert_select "label span", text: "#{@admin.full_name} (Super Admin, Site Admin)"
  end

  test "each list starts empty and only eligible admins can be saved" do
    log_in_as(@admin)
    reviewer("Tech", :technical_admin)
    reviewer("Deleted", :platform_admin).update_column(:deleted_at, Time.current)
    reviewer("Missing", :platform_admin).update!(email: nil)
    [ [ @club_path, [ @admin, @trip, @site ], @finance ], [ @finance_path, [ @admin, @finance ], @trip ] ].each do |path, eligible, invalid|
      get path
      assert_response :success
      assert_select "input[type=checkbox][name='user_ids[]'][checked]", count: 0
      assert_equal eligible.map(&:id).sort, css_select("input[name='user_ids[]'][type=checkbox]").map { |item| item["value"].to_i }.sort
      eligible.each { |user| assert_not_includes response.body, user.email }
      patch path, params: { user_ids: [ @admin.id, @admin.id ] }
      assert_response :see_other
      [ @member, invalid ].each do |other|
        patch path, params: { user_ids: [ other.id ] }
        assert_response :unprocessable_entity
        assert_select "[role=alert]"
      end
      get path
      assert_select "input[type=checkbox][name='user_ids[]'][checked]", count: 1
    end
    assert_equal 2, ReimbursementSubscription.count
    patch @club_path, params: { user_ids: [ "" ] }
    assert_empty ReimbursementSubscription.campsite_review
    assert_equal @admin, ReimbursementSubscription.finance.sole.user
    assert_no_enqueued_emails
  end

  test "settings authorization is inbox specific including coordinator scope and direct submissions" do
    get @club_path
    assert_redirected_to new_session_path
    trips(:yosemite).update!(campsite_coordinator: @finance)
    [ [ @trip, @club_path, @finance_path ], [ @site, @club_path, @finance_path ],
      [ @finance, @finance_path, @club_path ] ].each do |user, allowed, denied|
      log_in_as(user)
      get allowed
      assert_response :success
      patch allowed, params: { user_ids: [ user.id ] }
      assert_response :see_other
      get denied, as: :json
      assert_response :forbidden
      patch denied, params: { user_ids: [ @admin.id ], inbox: "finance" }, as: :json
      assert_response :forbidden
    end
    get admin_campsite_reviews_path
    assert_response :success
    assert_select "a", text: "Notify admins", count: 0
    log_in_as(@member)
    [ @club_path, @finance_path ].each do |path|
      patch path, params: { user_ids: [ @admin.id ] }, as: :json
      assert_response :forbidden
    end
  end

  test "new requests notify only their own inbox once and the first completed review hands off to finance" do
    log_in_as(@member)
    submit_campsite
    assert_no_enqueued_emails
    subscribe
    key = SecureRandom.uuid
    assert_enqueued_emails 2 do
      2.times { submit_campsite(key) }
    end
    request = @member.reimbursement_requests.find_by!(submission_key: key)
    assert_delivery([ @site, @trip ], edit_admin_campsite_review_path(request), title: "New campsite reservation for review")
    assert_no_enqueued_emails do
      patch reimbursement_path(request), params: { version: request.review_version, reimbursement_request: { fees_paid: "100" } }
      log_in_as(@trip)
      confirm(request.reload, { "user" => "1" })
    end
    assert_enqueued_emails(1) { confirm(request.reload) }
    assert_nil request.reload.campsite_id
    assert_delivery([ @finance ], edit_admin_reimbursement_request_path(request), amount: "$100.00")
    assert_no_enqueued_emails do
      confirm(request.reload)
      log_in_as(@member)
      patch reimbursement_path(request), params: { version: request.reload.review_version, reimbursement_request: { fees_paid: "110" } }
      assert_not request.reload.confirmed?
      log_in_as(@site)
      confirm(request)
      assert request.reload.confirmed?
      post admin_reimbursement_request_campsite_path(request), params: { version: request.review_version,
        campsite: { trip_id: trips(:yosemite).id, participant_capacity: 6, car_capacity: 2, site_number: "22" } }
      assert request.reload.campsite_id
    end
    log_in_as(@member)
    assert_enqueued_emails(1) { submit_expense }
    expense = @member.reimbursement_requests.club_expense.sole
    assert_delivery([ @finance ], edit_admin_reimbursement_request_path(expense), title: "Club expense ready for finance")
  end

  test "authorization, subscription and request status are checked again before sending" do
    subscribe
    log_in_as(@member)
    assert_enqueued_emails(2) { submit_campsite }
    @trip.roles.clear
    ReimbursementSubscription.find_by!(user: @site).destroy!
    assert_enqueued_emails(1) { submit_expense }
    @member.reimbursement_requests.club_expense.sole.withdrawn!
    assert_emails(0) { deliver_enqueued_emails }
    assert_no_enqueued_emails { submit_campsite }
  end

  private

  def reviewer(name, role)
    User.create!(first_name: name, last_name: "Reviewer", email: "#{name.downcase}@example.test", password: "password", roles: [ roles(role) ])
  end

  def subscribe
    [ @trip, @site ].each { |user| ReimbursementSubscription.create!(user: user, inbox: :campsite_review) }
    ReimbursementSubscription.create!(user: @finance, inbox: :finance)
  end

  def submit_campsite(key = SecureRandom.uuid)
    trip = trips(:yosemite)
    post reimbursements_path, params: { reimbursement_request: { campground_id: campgrounds(:hidden_valley).id,
      arrival_date: trip.start_date, checkout_date: trip.end_date, fees_paid: "99.47", submission_key: key } }
    assert_redirected_to reimbursements_path
  end

  def submit_expense
    post reimbursements_path, params: { reimbursement_request: { request_type: "club_expense", description: "Private dinner",
      paid_to: "Private cafe", expense_date: "2026-07-01", fees_paid: "99.47" } }
    assert_redirected_to reimbursements_path
  end

  def confirm(request, changes = request.review_fields.index_with { "1" })
    patch admin_campsite_review_path(request), params: { version: request.review_version, review_changes: changes }
    assert_redirected_to admin_campsite_reviews_path
  end

  def assert_delivery(users, path, title: "Campsite ready for reimbursement", amount: "$99.47")
    messages = capture_emails { deliver_enqueued_emails }
    assert_equal users.map(&:email).sort, messages.map { |message| message.to.sole }.sort
    messages.each do |message|
      assert_empty message.attachments
      [ message.text_part, message.html_part ].each do |part|
        assert_includes part.body.decoded, path
        assert_includes part.body.decoded, @member.full_name
        assert_includes part.body.decoded, amount
        assert_includes message.subject, title
      end
    end
  end
end

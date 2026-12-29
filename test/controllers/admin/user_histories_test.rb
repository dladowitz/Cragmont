require "test_helper"

class Admin::UserHistoriesTest < ActionDispatch::IntegrationTest
  setup do
    @holder = users(:sam)
    @site = campsites(:jtree_a)
    @site.update!(registered_by: @holder, registration_fee_cents: 3500)
  end

  test "a reservation follows the holder, including deleted trips and failed payouts without requests" do
    log_in_as users(:alex)
    @site.trip.soft_delete!
    payout(status: "failed", destination_identifier: "private@example.test")
    create_campsite_signup!(campsite: campsites(:yosemite_a), user: @holder)

    get financial_activity_admin_user_path(@holder)
    assert_response :success
    assert_select "#campsite-reservations" do
      assert_select "tbody tr", count: 1
      assert_select ".admin-record-title", /Hidden Valley.*Campsite #H4/m
      assert_select "a[href=?]", admin_trip_path(@site.trip, anchor: "admin-campsite-#{@site.id}"), text: @site.campground.name
      assert_select "th", text: "Trip", count: 0
      assert_select ".admin-record-title", text: /Joshua Tree Winter/, count: 0
      assert_select ".reservation-name .archived-status", "Deleted trip"
      assert_select "td", "Dec 4 – Dec 7, 2026"
      assert_select "td", "$35.00"
      assert_select ".danger-status", "Failed"
    end
    assert_select "#reimbursement-requests tbody", count: 0
    assert_not_includes response.body, "private@example.test"

    @site.update!(registered_by: nil)
    get financial_activity_admin_user_path(@holder)
    assert_select "#campsite-reservations tbody", count: 0
  end

  test "only the current attempt counts and payment details do not transfer to a new holder" do
    log_in_as assign_role(users(:alex), :finance_admin)
    payout(status: "failed")
    payout(status: "succeeded", completed_at: Time.utc(2026, 12, 8, 2))
    get financial_activity_admin_user_path(@holder)
    assert_select "#campsite-reservations td[data-label=Reimbursement]", /Paid.*12\/7\/26/m
    assert_select "#campsite-reservations .danger-status", count: 0
    @site.update!(registered_by: users(:alex))
    get financial_activity_admin_user_path(users(:alex))
    assert_select "#campsite-reservations td[data-label=Reimbursement]", /Check with Finance/
    assert_select "#campsite-reservations .success-status", count: 0
  end

  test "finance sees only the user's own submissions, including every status and pending reservations without a trip" do
    admin = User.create!(first_name: "Dick", last_name: "Leonard", email: "dick.leonard@example.test", password: "password")
    log_in_as assign_role(admin, :finance_admin)
    campsite = campsite_request
    other = expense(users(:alex))
    %w[denied withdrawn paid].each do |status|
      expense(@holder, status: status, denial_reason: ("Duplicate" if status == "denied"))
    end
    get financial_activity_admin_user_path(@holder)
    assert_response :success
    assert_select "#reimbursement-requests" do
      assert_select "tbody tr", count: 4
      assert_select "a[href=?]", edit_admin_reimbursement_request_path(campsite, status: "all"), text: "Hidden Valley"
      assert_select "a[href=?]", edit_admin_reimbursement_request_path(other, status: "all"), count: 0
      assert_equal [ "Expense", "Expense date(s)", "Amount", "Status", "Date submitted" ], css_select("#reimbursement-requests th").map(&:text)
      assert_select "td[data-label='Expense date(s)']", "Dec 4 – Dec 7, 2026"
      assert_select "td[data-label='Expense date(s)']", text: "11/20/26", count: 3
      assert_select "td[data-label='Date submitted']", "12/7/26"
      ReimbursementRequest::STATUSES.each { |status| assert_select ".status", text: status.humanize }
    end
  end

  test "site and trip admins only see the user's submissions in Campsite Review" do
    review = campsite_request
    expense(@holder)
    campsite_request(status: "withdrawn")
    campsite_request(campsite: @site)
    trip_admin = User.create!(first_name: "Bestor", last_name: "Robinson", email: "bestor@example.test", password: "password")
    [ users(:alex), assign_role(trip_admin, :trip_admin) ].each do |admin|
      log_in_as admin
      get financial_activity_admin_user_path(@holder)
      assert_response :success
      assert_select "#reimbursement-requests" do
        assert_select "tbody tr", count: 1
        assert_select "a[href=?]", edit_admin_campsite_review_path(review), text: "Hidden Valley"
        assert_select "a[href*='reimbursement_requests']", count: 0
      end
      assert_not_includes response.body, "Club supplies"
      delete session_path
    end
  end

  test "coordinators see only their trips and no requests" do
    coordinator = users(:alex)
    coordinator.roles.clear
    log_in_as coordinator.reload
    campsites(:yosemite_b).update!(registered_by: @holder)
    campsite_request
    expense(@holder)
    get financial_activity_admin_user_path(@holder)
    assert_response :success
    assert_select "#campsite-reservations tbody tr", count: 1, text: /Campsite #A13/
    assert_select "#reimbursement-requests", count: 0
    assert_not_includes response.body, @site.campground.name
  end

  test "each history keeps the other history's page and handles out of range pages" do
    log_in_as assign_role(users(:alex), :platform_admin)
    10.times do |i|
      @site.dup.update!(site_number: "B#{i}")
    end
    11.times { expense(@holder) }
    get financial_activity_admin_user_path(@holder, requests_page: 2, reservations_page: 99)
    assert_response :success
    assert_select "#campsite-reservations tbody tr", count: 1
    assert_select "#reimbursement-requests tbody tr", count: 1
    assert_select "#campsite-reservations nav a[href=?]", financial_activity_admin_user_path(@holder, requests_page: 2, reservations_page: 1, anchor: "campsite-reservations")
  end

  private

  def payout(**options)
    ledger = @site.campsite_reimbursement || @site.create_campsite_reimbursement!
    ledger.attempts.create!(source: "paypal", recipient: @holder, trip_name: @site.trip.name,
      site_label: @site.site_number, method: "paypal", amount_cents: 3500, **options)
  end

  def campsite_request(**options)
    @holder.reimbursement_requests.create!(campground: @site.campground, campsite_number: "B2", arrival_date: @site.arrival_date,
      checkout_date: @site.checkout_date, fees_paid: 42, created_at: Time.utc(2026, 12, 8, 2), **options)
  end

  def expense(user, **options)
    user.reimbursement_requests.create!(request_type: "club_expense", expense_date: Date.new(2026, 11, 20),
      description: "Club supplies", fees_paid: 22, **options)
  end
end

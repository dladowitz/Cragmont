require "test_helper"

class Admin::CampsiteReimbursementsControllerTest < ActionDispatch::IntegrationTest
  setup do
    campsites(:yosemite_a).update!(registration_fee: "84.25")
    campsites(:yosemite_b).update!(registration_fee: "0")
    campsites(:jtree_a).update!(
      registration_fee: "92.50",
      registration_reimbursed_at: Time.zone.local(2026, 8, 18),
      registration_reimbursed_by: users(:sam),
      registration_reimbursement_method: "venmo",
      registration_reimbursement_recorded_by: users(:alex)
    )
    users(:alex).roles = [ roles(:platform_admin) ]
    log_in_as(users(:alex))
  end

  test "each reimbursement form has unique controls and matching labels" do
    campsites(:yosemite_b).update!(registration_fee: "25")
    get admin_campsite_reimbursements_url

    forms = css_select(".campsite-registration-reimbursement-modal form")
    assert_equal 2, forms.size
    ids = forms.flat_map { |form| form.css("[id]").map { |input| input["id"] } }
    assert_equal ids.uniq, ids
    forms.each do |form|
      form.css("label[for]").each do |label|
        assert_equal 1, form.css("[id='#{label['for']}']").size
      end
    end
  end

  test "defaults to positive-fee unreimbursed campsites" do
    excluded_day_trip_campsite = create_excluded_campsite!("Day Trip Site", "day_trip")
    excluded_class_campsite = create_excluded_campsite!("Class Trip Site", "class_trip")
    excluded_deleted_campsite = create_excluded_campsite!("Deleted Trip Site", "camping", deleted: true)

    get admin_campsite_reimbursements_url

    assert_response :success
    assert_select "form.campsite-reimbursement-filter-form[data-turbo='false']", count: 1
    assert_select "label[for='reimbursement_status']", text: "View Reimbursements"
    assert_select "select[name='reimbursement_status[]']" do
      assert_select "option[value='unreimbursed'][selected]"
      assert_select "option[value='reimbursed']:not([selected])"
      assert_select "option[value='all']:not([selected])", text: "All reimbursements"
    end
    assert_select ".campsite-reimbursement-filter-form input[type='submit']", count: 0
    assert_select ".campsite-reimbursement-filter-actions button[type='submit'][name='format'][value='csv']", text: "Download CSV Report", count: 1
    assert_select "#campsite-reimbursement-#{campsites(:yosemite_a).id}", count: 1
    assert_select "#campsite-reimbursement-#{campsites(:yosemite_b).id}", count: 0
    assert_select "#campsite-reimbursement-#{campsites(:jtree_a).id}", count: 0
    assert_select "#campsite-reimbursement-#{excluded_day_trip_campsite.id}", count: 0
    assert_select "#campsite-reimbursement-#{excluded_class_campsite.id}", count: 0
    assert_select "#campsite-reimbursement-#{excluded_deleted_campsite.id}", count: 0
  end

  test "all filter shows every campsite from non-deleted camping trips" do
    trips(:jtree).update!(status: "archived")

    get admin_campsite_reimbursements_url, params: { filters: "1", reimbursement_status: [ "all" ] }

    assert_response :success
    assert_select "select option[value='all'][selected]"
    assert_select "table.campsite-reimbursement-table", count: 2
    assert_select "th", text: "Campground", count: 2
    assert_select "th", text: "Site Number", count: 2
    assert_select "th[scope=col]", text: "Reserved by", count: 2
    assert_select "td[data-label='Reserved by']", text: campsites(:yosemite_a).registered_by.full_name
    assert_select "th", text: "Fees paid", count: 2
    assert_select "th", text: "Actions", count: 2
    assert_select "th", text: "Status", count: 2
    assert_select "#campsite-reimbursement-#{campsites(:yosemite_a).id}" do
      assert_select "td", text: "Upper Pines"
      assert_select "td", text: "A12"
      assert_select "td", text: "Alex Rivera"
      assert_select "td", text: "$84.25"
      assert_select "td[data-label='Status'] .status.danger-status", text: "Not reimbursed"
      assert_select "td[data-label='Status'] time", count: 0
    end
    assert_select "#campsite-reimbursement-#{campsites(:yosemite_b).id}" do
      assert_select "td", text: "None"
      assert_select "td", text: "$0.00"
    end
    assert_select "#campsite-reimbursement-#{campsites(:jtree_a).id}" do
      assert_select "td[data-label='Actions']", text: /Manually sent · Venmo/
      assert_select "td[data-label='Status']", text: /Reimbursed\s+8\/18\/26/
    end
    assert_select "#campsite-reimbursement-trip-#{trips(:jtree).id} h3", text: "Joshua Tree Winter"
    assert_select "#campsite-reimbursement-trip-#{trips(:jtree).id}", text: /Archived/
  end

  test "reimbursed filter shows only campsites with a reimbursement date" do
    get admin_campsite_reimbursements_url, params: { filters: "1", reimbursement_status: [ "reimbursed" ] }

    assert_response :success
    assert_select "select option[value='reimbursed'][selected]"
    assert_select "#campsite-reimbursement-#{campsites(:jtree_a).id}", count: 1
    assert_select "#campsite-reimbursement-#{campsites(:yosemite_a).id}", count: 0
    assert_select "#campsite-reimbursement-#{campsites(:yosemite_b).id}", count: 0
  end

  test "legacy combined selection can be reapplied or exported from the dropdown" do
    [ :html, :csv ].each do |format|
      get admin_campsite_reimbursements_url(format: format), params: {
        filters: "1", reimbursement_status: [ "reimbursed,unreimbursed" ]
      }

      assert_response :success
      if format == :html
        assert_select "select option[value='reimbursed,unreimbursed'][selected]"
        assert_select "#campsite-reimbursement-#{campsites(:yosemite_b).id}", count: 0
      else
        assert_equal %w[A12 H4], CSV.parse(response.body, headers: true).map { |row| row["Site Number"] }
      end
    end
  end

  test "multiple reimbursement filters combine their results" do
    get admin_campsite_reimbursements_url, params: {
      filters: "1",
      reimbursement_status: %w[unreimbursed reimbursed]
    }

    assert_response :success
    assert_select "select option[value='reimbursed,unreimbursed'][selected]"
    assert_select "#campsite-reimbursement-#{campsites(:yosemite_a).id}", count: 1
    assert_select "#campsite-reimbursement-#{campsites(:jtree_a).id}", count: 1
    assert_select "#campsite-reimbursement-#{campsites(:yosemite_b).id}", count: 0
  end

  test "downloads a CSV report using the selected filters" do
    get admin_campsite_reimbursements_url(format: :csv), params: {
      filters: "1",
      reimbursement_status: [ "reimbursed" ]
    }

    assert_response :success
    assert_equal "text/csv", response.media_type
    assert_match "campsite-reimbursements-#{Date.current.iso8601}.csv", response.headers["Content-Disposition"]

    report = CSV.parse(response.body, headers: true)
    assert_equal [
      "Trip",
      "Trip Start",
      "Trip End",
      "Campground",
      "Site Number",
      "Registered by",
      "Fees paid",
      "Reimbursed",
      "Reimbursed On",
      "Payout Status",
      "Payout Method",
      "Payout Fee"
    ], report.headers
    assert_equal 1, report.size
    assert_equal "Joshua Tree Winter", report.first["Trip"]
    assert_equal "H4", report.first["Site Number"]
    assert_equal "92.50", report.first["Fees paid"]
    assert_equal "Yes", report.first["Reimbursed"]
    assert_equal "2026-08-18", report.first["Reimbursed On"]
  end

  test "groups trips oldest first and campsites by campground and site number" do
    older_trip = create_camping_trip!("Ancient Granite", Date.new(2025, 5, 1))
    create_campsite!(older_trip, "Z9", registration_fee_cents: 5_000)
    campsites(:yosemite_b).update!(registration_fee: "60")

    get admin_campsite_reimbursements_url

    assert_operator response.body.index("Ancient Granite"), :<, response.body.index("Yosemite Valley Spring")
    assert_operator response.body.index("campsite-reimbursement-#{campsites(:yosemite_a).id}"), :<, response.body.index("campsite-reimbursement-#{campsites(:yosemite_b).id}")
  end

  test "trip and site admins and assigned coordinators cannot access the full list or export" do
    actor = create_user!("trip-access@example.com")
    log_in_as(actor)
    [ :trip_admin, :super_admin, nil ].each do |role|
      actor.roles = role ? [ roles(role) ] : []
      trips(:yosemite).update!(campsite_coordinator: actor) unless role
      get admin_trips_path
      assert_response :success
      assert_select ".admin-nav a[href=?]", admin_campsite_reimbursements_path, count: 0
      assert_select ".admin-nav summary", text: "Finances", count: 0
      get admin_campsite_reimbursements_path
      assert_redirected_to root_path
      get admin_campsite_reimbursements_path(format: :csv), params: { filters: "1", reimbursement_status: [ "all" ] }
      assert_response :forbidden
      assert_empty response.body
    end
  end

  test "an assignment only grants reimbursement details for that trip" do
    actor = users(:sam)
    actor.roles = [ roles(:super_admin) ]
    trips(:yosemite).update!(campsite_coordinator: actor)
    log_in_as(actor)
    get admin_trip_path(trips(:yosemite))
    assert_select ".campsite-fee-summary .campsite-registration"
    assert_select ".trip-reimbursement-summary"
    assert_select ".admin-nav a[href=?]", admin_campsite_reimbursements_path, count: 0
    get admin_trip_path(trips(:jtree))
    assert_select ".trip-reimbursement-summary, .campsite-fee-summary", count: 0
    get admin_campsite_reimbursements_path(format: :csv)
    assert_response :forbidden
  end

  test "finance access allows viewing and exporting even when assigned to a trip" do
    actor = users(:sam)
    actor.roles = [ roles(:trip_admin), roles(:finance_admin) ]
    trips(:yosemite).update!(campsite_coordinator: actor)
    log_in_as(actor)
    get admin_campsite_reimbursements_path
    assert_response :success
    assert_select ".admin-nav a[href=?]", admin_campsite_reimbursements_path
    get admin_campsite_reimbursements_path(format: :csv)
    assert_response :success
    assert_equal "text/csv", response.media_type
  end

  test "campsite recording shows the saved provider and only current admins in role order" do
    site = campsites(:yosemite_a)
    member = users(:sam)
    site.update!(registered_by: member)
    combined = User.create!(first_name: "Zoe", last_name: "Finance", password: "password",
      roles: [ roles(:finance_admin), roles(:platform_admin), roles(:trip_admin) ])
    payer = User.create!(first_name: "Amy", last_name: "Trip", password: "password", roles: [ roles(:trip_admin) ])
    field = "#campsite-reimbursement-#{site.id} .request-manual-reimbursement"
    get admin_campsite_reimbursements_path
    assert_select "#{field} select[name='campsite[registration_reimbursement_method]'] option[selected][value]:not([value=''])", count: 0
    destination = member.create_payout_destination!(wallet: "venmo", identifier: "test-wallet", confirmed_at: Time.current)
    %w[venmo paypal].each do |method|
      destination.update!(wallet: "paypal", paypal_recipient_type: "PAYPAL_ME", identifier: "TestWallet") if method == "paypal"
      get admin_campsite_reimbursements_path
      assert_select field do
        assert_equal [ "Reserved by", "Campsite", "Dates", "Amount", "Recorded by" ], css_select("#{field} dt").map(&:text)
        assert_select "dd", text: member.full_name
        assert_select "dd", text: "$84.25"
        assert_select "dd", text: "#{users(:alex).full_name} (you)"
        assert_select ".wallet-payment-action, .requester-account, .reimbursement-copy-icon", count: 0
        assert_select "select[name='campsite[registration_reimbursement_method]'] option[selected][value=?]", method
        options = css_select("select[name='campsite[registration_reimbursed_by_id]'] option").drop(1)
        assert_equal [ combined.id, users(:alex).id, payer.id ], options.map { |option| option["value"].to_i }
        assert_equal "Zoe Finance (Finance Admin, Super Admin, Trip Admin)", options.first.text
        assert_equal "Amy Trip (Trip Admin)", options.last.text
      end
    end
  end

  test "direct recording rejects removed roles, changed campsites, missing versions and repeat submissions" do
    site = campsites(:yosemite_a)
    path = record_registration_reimbursement_admin_trip_campsite_path(site.trip, site)
    payer = assign_role(users(:sam), :trip_admin)
    fields = { manual_version: site.manual_reimbursement_version, campsite: { registration_reimbursed_by_id: payer.id,
      registration_reimbursed_at: Date.current.iso8601, registration_reimbursement_method: "check" } }
    assert_no_difference "CampsiteReimbursementAttempt.count" do
      payer.roles.clear
      patch path, params: fields
      assert_match(/current admin/, flash[:alert])
      assign_role(payer, :trip_admin)
      patch path, params: fields.except(:manual_version)
      assert_match(/changed/, flash[:alert])
      site.update!(registration_fee: "92")
      patch path, params: fields
      assert_match(/changed/, flash[:alert])
    end
    fields[:manual_version] = site.reload.manual_reimbursement_version
    assert_difference "CampsiteReimbursementAttempt.count", 1 do
      2.times { patch path, params: fields }
    end
    assert_equal payer, site.reload.reimbursement_attempt.manual_sender
    assert_equal users(:alex), site.reimbursement_attempt.initiated_by
  end

  test "records reimbursement and returns to the preserved index filter" do
    assign_role(users(:sam), :trip_admin)
    patch record_registration_reimbursement_admin_trip_campsite_url(trips(:yosemite), campsites(:yosemite_a)), params: {
      manual_version: campsites(:yosemite_a).reload.manual_reimbursement_version,
      return_to: "campsite_reimbursements",
      filters: "1",
      reimbursement_status: %w[unreimbursed reimbursed],
      campsite: {
        registration_reimbursed_at: "2026-09-04",
        registration_reimbursed_by_id: users(:sam).id,
        registration_reimbursement_method: "venmo",
        registration_reimbursement_notes: "Sent from the finance queue"
      }
    }

    assert_redirected_to admin_campsite_reimbursements_url(
      filters: "1",
      reimbursement_status: %w[unreimbursed reimbursed]
    )
    campsite = campsites(:yosemite_a).reload
    assert_equal Date.new(2026, 9, 4), campsite.reimbursement_completed_at.to_date
    assert_equal users(:alex), campsite.reimbursement_attempt.initiated_by
    assert_equal "On belay! Campsite reimbursement was recorded.", flash[:notice]
  end

  test "invalid reimbursement returns to the index with an error" do
    assign_role(users(:sam), :trip_admin)
    patch record_registration_reimbursement_admin_trip_campsite_url(trips(:yosemite), campsites(:yosemite_a)), params: {
      manual_version: campsites(:yosemite_a).reload.manual_reimbursement_version,
      return_to: "campsite_reimbursements",
      reimbursement_status: [ "all" ],
      campsite: {
        registration_reimbursed_at: "",
        registration_reimbursed_by_id: users(:sam).id,
        registration_reimbursement_method: "venmo"
      }
    }

    assert_redirected_to admin_campsite_reimbursements_url(filters: "1", reimbursement_status: [ "all" ])
    assert_match "Wow, that was a whipper.", flash[:alert]
    assert_nil campsites(:yosemite_a).reload.registration_reimbursed_at
  end

  private

  def create_excluded_campsite!(name, trip_type, deleted: false)
    trip = create_camping_trip!(name, Date.new(2027, 1, 1))
    campsite = create_campsite!(trip, "X1", registration_fee_cents: 7_500)
    trip.update_column(:trip_type, trip_type)
    trip.update_column(:deleted_at, Time.current) if deleted
    campsite
  end

  def create_camping_trip!(name, start_date)
    Trip.create!(
      name: name,
      location: "Test Crag",
      start_date: start_date,
      end_date: start_date + 2.days,
      description: "A test trip.",
      status: "published",
      trip_type: "camping"
    )
  end

  def create_campsite!(trip, site_number, registration_fee_cents:)
    Campsite.create!(
      trip: trip,
      campground: campgrounds(:upper_pines),
      site_number: site_number,
      arrival_date: trip.start_date,
      checkout_date: trip.end_date,
      participant_capacity: 4,
      car_capacity: 1,
      registration_fee_cents: registration_fee_cents
    )
  end

  def create_user!(email)
    User.create!(
      first_name: "Casey",
      last_name: "Crux",
      email: email,
      password: "password"
    )
  end
end

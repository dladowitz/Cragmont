require "test_helper"

class Admin::UsersControllerTest < ActionDispatch::IntegrationTest
  setup do
    log_in_as(users(:alex))
  end

  test "can view users index" do
    User.create!(first_name: "Alex", last_name: "Boulder", email: "alex-boulder@example.com", password: "password")
    User.create!(first_name: "Aaron", last_name: "Anchor", email: "aaron-anchor@example.com", password: "password")
    User.create!(first_name: "Alex", last_name: "Arete", email: "alex-arete@example.com", password: "password")

    get admin_users_url

    assert_response :success
    assert_select "h1.visually-hidden"
    assert_select "h2", "User directory"
    assert_select "head meta[name='format-detection'][content='telephone=no']", count: 1
    assert_select ".admin-user-phone", users(:sam).phone
    assert_select ".admin-user-phone a", count: 0
    assert_select ".admin-nav details a[aria-current=page][href=?]", admin_users_path, text: "Users"
    assert_select "th", text: "Default Password"
    assert_select "a", text: "Alex Rivera"
    assert_select "tr", text: /Alex Rivera/ do
      assert_select ".member-icon[aria-label='Club member']", count: 1
      assert_select ".visually-hidden", text: "Club member"
      assert_select "td", text: "Yes"
    end
    assert_select "tr", text: /Sam Lee/ do
      assert_select ".member-icon", count: 0
      assert_select ".member-icon-placeholder", count: 1
      assert_select "td", text: "No"
    end
    names = css_select("tbody tr .user-name-cell a").map { |link| link.text.squish }
    assert_equal [
      "Aaron Anchor",
      "Alex Arete",
      "Alex Boulder",
      "Alex Rivera",
      "Sam Lee"
    ], names.first(5)
  end

  test "users index shows default password status" do
    guest = User.create!(
      first_name: "Gina",
      last_name: "Guest",
      email: "admin-default-password@example.com",
      password: User::DEFAULT_GUEST_PASSWORD,
      default_password: true
    )

    get admin_users_url

    assert_response :success
    assert_select "tr", text: /Gina Guest/ do
      assert_select "td", text: "Yes"
    end
    assert guest.default_password?
  end

  test "can view user details" do
    get admin_user_url(users(:alex))
    assert_select ".admin-nav details a[aria-current=location][href=?]", admin_users_path, text: "Users"

    assert_response :success
    assert_select "h1.visually-hidden"
    assert_select ".panel-header", text: /Alex Rivera/
    assert_select ".details-list dt", text: "Club member", count: 0
    assert_select ".profile-name h2 + .success-status", text: "Member"
    assert_select ".details-list dt", text: "Default Password"
    assert_select ".details-list dd", text: "No"
    assert_select ".details-list dt", text: "Cragmont site roles"
    assert_select ".details-list dd", text: "Site Admin"
    assert_select "h2", "Waivers"
    assert_select "button", text: "Send Waiver Signing Request"
    assert_select "dialog.admin-participant-link-modal" do
      assert_select "h2", "Send a request to sign the Cragmont waiver"
      assert_select "a.missing-details-link[href*='/waiver_requests/']", text: "Waiver Link"
      assert_select "button", text: "Copy Link"
      assert_select "button", text: "Email Link to User"
    end
    assert_select "section.panel", text: /No waivers signed yet/
    assert_select "dialog#delete-user-dialog" do
      assert_select "h2", "Delete this user?"
      assert_select "#delete-user-description strong", "Alex Rivera."
      assert_select "button[autofocus]", "Cancel"
      assert_select "form[action='#{admin_user_path(users(:alex))}'][data-turbo-confirm]", count: 0
      assert_select "form[action='#{admin_user_path(users(:alex))}'] input[name='_method'][value='delete']"
    end
    assert_select "a", text: "Yosemite Valley Spring"
  end

  test "trip admins can view users without being offered Site Admin actions" do
    users(:sam).roles << roles(:trip_admin)
    log_in_as(users(:sam))
    get admin_user_url(users(:alex))

    assert_response :success
    assert_select "a[href='#{edit_admin_user_path(users(:alex))}']", count: 0
    assert_select "button", text: "Delete user", count: 0
  end

  test "user details show signed up trips with transactions" do
    assign_role(users(:alex), :finance_admin)
    user = users(:sam)
    signup = create_campsite_signup!(campsite: campsites(:yosemite_a), user: user)
    signup.payments.create!(
      source: "stripe",
      status: "paid",
      amount_cents: 5500,
      paid_at: Time.zone.local(2026, 6, 2, 12, 0),
      stripe_payment_intent_id: "pi_admin_user_sam"
    )
    day_trip = create_day_trip!(name: "Vent 5 Admin Profile", start_date: Date.new(2026, 9, 12))
    DayTripSignup.create!(
      trip: day_trip,
      user: user,
      status: "waitlisted",
      climbing_abilities: [ "top_rope" ]
    )

    get admin_user_url(user)

    assert_response :success
    assert_select "h2", "Trips and Transactions"
    assert_select "table.user-trip-history-table" do
      trip_rows = css_select("tbody").first.children.select { |child| child.element? && child.name == "tr" }

      assert_equal [
        "Trip",
        "Signup",
        "Dates",
        "Transactions"
      ], css_select("thead").first.css("th").map { |header| header.text.strip }
      assert_equal 2, trip_rows.size
      assert_select "a[href='#{admin_trip_path(trips(:yosemite))}']", text: "Yosemite Valley Spring"
      assert_select "a[href='#{admin_trip_path(day_trip)}']", text: "Vent 5 Admin Profile"
      assert_select ".status", text: "Confirmed"
      assert_select ".status", text: "Waitlisted"
      assert_select "td", text: "$55.00"
      assert_select ".transaction-status", text: "Paid"
      assert_select ".user-trip-transaction-summary .muted", text: "6/2/26"
      assert_select "button", text: "View"
      assert_select "td", text: /No transactions yet/
    end
    assert_select "dialog.transaction-details-modal" do
      assert_select "dt", text: "Participant"
      assert_select "dd", text: "Sam Lee"
      assert_select "dt", text: "Source"
      assert_select "dd", text: "Stripe"
      assert_select "dt", text: "Remaining refundable"
      assert_select "dt", text: "Waived reason"
      assert_select "dt", text: "Trip", count: 0
    end
  end

  test "can email standalone waiver signing request" do
    assert_difference "ActionMailer::Base.deliveries.size", 1 do
      post email_waiver_request_admin_user_url(users(:sam)), as: :json
    end

    assert_response :success
    response_body = JSON.parse(response.body)
    assert_equal "Email sent", response_body.fetch("button_text")
    mail = ActionMailer::Base.deliveries.last
    assert_equal [ users(:sam).email ], mail.to
    assert_equal "Cragmont Waiver Signing Request", mail.subject
    assert_match %r{/waiver_requests/}, mail.text_part.body.decoded
  end

  test "waiver signing request email requires user email" do
    user = User.create!(first_name: "No", last_name: "Email", email: nil, password: "password")

    assert_no_difference "ActionMailer::Base.deliveries.size" do
      post email_waiver_request_admin_user_url(user), as: :json
    end

    assert_response :unprocessable_entity
    response_body = JSON.parse(response.body)
    assert_equal "Email failed", response_body.fetch("button_text")
  end

  test "user details show waiver history with modal download" do
    travel_to Time.utc(2026, 12, 22, 3, 30)
    signup = create_campsite_signup!(campsite: campsites(:yosemite_a), user: users(:sam))
    waiver = attach_test_waiver_to(signup).waiver

    get admin_user_url(users(:sam))

    assert_response :success
    assert_select "h2", "Waivers"
    assert_select ".profile-name h2 + .warning-status", text: "Non-member"
    assert_select ".admin-user-waivers-table" do
      assert_select "td.admin-record-title", text: "Dec 21, 2026"
      assert_select "td", text: "2026"
      assert_select "th", text: "Type", count: 0
      assert_select "td", text: "Annual adult", count: 0
      assert_select "td", text: "Yosemite Valley Spring"
      assert_select "a[aria-controls='waiver-pdf'][href=?]", admin_waiver_path(waiver), text: "View"
    end
    assert_select "dialog#waiver-pdf" do
      assert_select "iframe.waiver-document-iframe:not([src])"
      assert_select "a[download]", text: "Download"
    end
  end

  test "financial activity links from user details and keeps account and provider settings on its own page" do
    log_in_as assign_role(users(:alex), :platform_admin)
    get admin_user_url(users(:sam))
    assert_select "a[href=?]", financial_activity_admin_user_path(users(:sam)), text: "View financial activity"
    assert_select "#campsite-reservations, #reimbursement-requests, .payout-destination-value, [data-controller=payment-provider]", count: 0
    get financial_activity_admin_user_path(users(:sam))
    assert_response :success
    assert_includes response.headers["Cache-Control"], "no-store"
    assert_select "a[href=?]", admin_user_path(users(:sam)), text: "Back to user"
    titles = css_select(".panel > h2, .panel > .panel-header > div > h2").map { |heading| heading.text.strip }
    assert_equal [ "Financial activity", "Reimbursement requests", "Campsite reservations", "Reimbursement Account", "Payment Provider" ], titles
    assert_select "#campsite-reservations", /No campsite reservations to show/
    assert_select "#reimbursement-requests", /No reimbursement requests to show/
  end

  test "user details show standalone waiver minors" do
    signature = WaiverSignatureData.new(SIGNATURE_DATA_URL)
    waiver = WaiverCreator.new(
      user: users(:sam),
      signature: signature,
      acknowledged_at: Time.current,
      request: ActionDispatch::TestRequest.create,
      minor_attributes: [
        { first_name: "Mika", last_name: "Lee", age: "12", relationship: "Child" }
      ]
    ).create!

    get admin_user_url(users(:sam))

    assert_response :success
    assert_select ".admin-user-waivers-table" do
      assert_select "td", text: "Trip with minors", count: 0
      assert_select "td", text: "Standalone"
      assert_select "td", text: "Mika Lee"
      assert_select "a[aria-controls='waiver-pdf'][href=?]", admin_waiver_path(waiver), text: "View"
    end
  end

  test "any admin access can view user details" do
    trips(:jtree).update!(campsite_coordinator: users(:sam))
    log_in_as(users(:sam))

    get admin_user_url(users(:alex))

    assert_response :success
    assert_select ".panel-header", text: /Alex Rivera/
  end

  test "user details show default password status" do
    guest = User.create!(
      first_name: "Gina",
      last_name: "Guest",
      email: "admin-default-password-detail@example.com",
      password: User::DEFAULT_GUEST_PASSWORD,
      default_password: true
    )

    get admin_user_url(guest)

    assert_response :success
    assert_select ".details-list dt", text: "Default Password"
    assert_select ".details-list dd", text: "Yes"
  end

  test "can create user" do
    assert_difference "User.count", 1 do
      post admin_users_url, params: {
        user: {
          first_name: "Morgan",
          last_name: "Chen",
          email: "morgan@example.com",
          phone: "555-0102",
          member: "1",
          password: "password",
          password_confirmation: "password"
        }
      }
    end

    assert_redirected_to admin_user_url(User.order(:created_at).last)
    assert User.order(:created_at).last.member?
  end

  test "can render new user form" do
    get new_admin_user_url

    assert_response :success
    assert_select "fieldset legend", text: "Roles"
    assert_select "input[type='checkbox'][name='user[role_ids][]']", count: 2
  end

  test "can update user" do
    trip_role = roles(:trip_admin)

    patch admin_user_url(users(:sam)), params: {
      user: {
        first_name: "Samantha",
        last_name: users(:sam).last_name,
        email: users(:sam).email,
        phone: users(:sam).phone,
        member: users(:sam).member,
        role_ids: [ trip_role.id ]
      }
    }

    assert_redirected_to admin_user_url(users(:sam))
    assert_equal "Samantha", users(:sam).reload.first_name
    assert users(:sam).trip_admin?
  end

  test "admin create requires password" do
    assert_no_difference "User.count" do
      post admin_users_url, params: {
        user: {
          first_name: "No",
          last_name: "Password",
          email: "nopassword@example.com",
          member: "0"
        }
      }
    end

    assert_response :unprocessable_entity
    assert_select ".form-errors", text: /Password can't be blank/
  end

  test "admin edit can leave password blank" do
    patch admin_user_url(users(:alex)), params: {
      user: {
        first_name: users(:alex).first_name,
        last_name: "Updated",
        email: users(:alex).email,
        phone: users(:alex).phone,
        member: users(:alex).member,
        password: "",
        password_confirmation: ""
      }
    }

    assert_redirected_to admin_user_url(users(:alex))
    assert_equal "Updated", users(:alex).reload.last_name
    assert users(:alex).authenticate("password")
  end

  test "can render edit user form" do
    get edit_admin_user_url(users(:alex))

    assert_response :success
    assert_select "fieldset.radio-field"
    assert_select "input[type=radio][name='user[member]'][value=true]"
    assert_select "input[type=radio][name='user[member]'][value=false]"
  end

  test "can delete unassigned user" do
    user = User.create!(first_name: "Unused", last_name: "Person", password: "password")

    assert_difference "User.count", -1 do
      delete admin_user_url(user)
    end

    assert_redirected_to admin_users_url
    assert User.deleted.exists?(user.id)
  end

  test "deleting reimbursement staff keeps the campsite editable and preserves payment history" do
    sender = User.create!(first_name: "Pat", last_name: "Sender", password: "password")
    recorder = User.create!(first_name: "Kim", last_name: "Recorder", password: "password")
    site = campsites(:yosemite_a)
    paid_at = 1.day.ago.change(usec: 0)
    site.update!(registration_reimbursed_at: paid_at, registration_reimbursement_method: "venmo",
      registration_reimbursed_by: sender, registration_reimbursement_recorded_by: recorder)
    # Older payments have both campsite references and a permanent ledger entry.
    attempt = site.create_campsite_reimbursement!.attempts.create!(
      source: "manual", method: "venmo", status: "succeeded", completed_at: paid_at,
      trip_name: site.trip.name, site_label: site.site_number, amount_cents: 3500,
      manual_sender: sender, manual_sender_name: sender.full_name,
      initiated_by: recorder, initiator_name: recorder.full_name)

    users(:alex).roles << roles(:platform_admin)
    delete admin_user_url(sender), as: :turbo_stream
    assert_redirected_to admin_users_url
    assert_equal sender, site.reload.registration_reimbursed_by
    delete admin_deleted_user_url(sender), as: :turbo_stream
    assert_redirected_to admin_deleted_users_url
    assert_not User.with_deleted.exists?(sender.id)
    assert_nil site.reload.registration_reimbursed_by_id
    assert_equal recorder.id, site.registration_reimbursement_recorded_by_id
    assert site.valid?

    delete admin_user_url(recorder), as: :turbo_stream
    assert_redirected_to admin_users_url
    delete admin_deleted_user_url(recorder), as: :turbo_stream
    assert_redirected_to admin_deleted_users_url
    assert_not User.with_deleted.exists?(recorder.id)
    assert_nil site.reload.registration_reimbursement_recorded_by_id
    assert site.valid?
    assert_equal paid_at, site.reimbursement_completed_at
    assert_equal 3500, attempt.reload.amount_cents
    assert_nil attempt.manual_sender_id
    assert_nil attempt.initiated_by_id
    assert_equal sender.full_name, attempt.manual_sender_name
    assert_equal recorder.full_name, attempt.initiator_name
  end

  test "cannot delete assigned campsite coordinator" do
    assert_no_difference "User.count" do
      delete admin_user_url(users(:alex))
    end

    assert_redirected_to admin_user_url(users(:alex))
  end

  private

  def create_day_trip!(name:, start_date:)
    Trip.create!(
      trip_type: "day_trip",
      name: name,
      location: "Marin Coast",
      start_date: start_date,
      description: "Single day cragging.",
      status: "published",
      meeting_time: "08:30",
      meeting_location: "Vent 5 Parking Trailhead",
      meeting_location_url: "https://maps.google.com/?q=Vent+5",
      late_arrival_instructions: "If you are running late, hike toward the main wall.",
      participant_capacity: 8,
      climbing_types: [ "sport" ]
    )
  end
end

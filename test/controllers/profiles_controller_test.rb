require "test_helper"

class ProfilesControllerTest < ActionDispatch::IntegrationTest
  test "public header groups profile and log out under the signed in name" do
    log_in_as(users(:alex))

    get trips_url

    assert_response :success
    assert_select ".public-nav .account-nav summary", text: "Alex Rivera"
    assert_select ".public-nav .account-nav a[href='#{profile_path}']", text: "Profile"
    assert_select ".public-nav .account-nav form[action='#{session_path}'] button", text: "Log out"
    assert_select ".public-nav > a[href='#{profile_path}']", count: 0
  end

  test "logged in user can view profile" do
    log_in_as(users(:alex))

    get profile_url

    assert_response :success
    assert_select "body.profile-show-page"
    assert_select ".background-image-caption", "Castle Valley, UT. Castleton Tower."
    assert_select "h1", "Alex Rivera"
    assert_select ".details-list dt", text: "Email"
    assert_select ".details-list dd", text: "alex@example.com"
    assert_select ".details-list dt", text: "Phone"
    assert_select ".details-list dd", text: "555-0100"
    assert_select ".details-list dt", text: "Club member", count: 0
    assert_select ".profile-name h1 + .success-status", text: "Member"
    assert_select ".details-list dt", text: "Latest signed waiver"
    assert_select ".details-list .profile-reimbursement-account dt", "Reimbursement account"
    assert_select ".profile-reimbursement-account .payout-destination-value", count: 0
    assert_select ".profile-finance-links a[href=?]", edit_profile_payout_destination_path, text: "Add reimbursement account", count: 1
    assert_select "a[href='#{new_profile_waiver_path}']", text: "Sign waiver", count: 1
    assert_select "a[href='#{edit_profile_path}']", text: "Edit profile"
    assert_select "button", text: "Delete account", count: 0
    assert_select "main .user-trip-history-table, main a[href=?]", admin_trip_path(trips(:yosemite)), count: 0
    assert_select "main h2", text: /Trips and Transactions|Coordinated trips/, count: 0
    assert_select "h2", text: "Inbox"
    assert_select "a[href='#{help_requests_path}']", text: "All Help Requests"
    assert_select "p.muted", text: "No help requests yet."
    assert_select "dialog.confirmation-modal", count: 0
    assert_select ".account-nav .my-trips-nav summary", "My Trips"
    assert_equal [ "Trips and transactions", "Coordinated trips" ], css_select(".my-trips-nav a").map(&:text)
  end

  test "profile shows latest waiver modal and download action" do
    travel_to Time.utc(2026, 6, 2, 1, 15)
    signup = create_campsite_signup!(campsite: campsites(:yosemite_a), user: users(:sam))
    waiver = attach_test_waiver_to(signup).waiver
    log_in_as(users(:sam))

    get profile_url

    assert_response :success
    inline_path = "#{rails_blob_path(waiver.document, disposition: "inline")}#view=FitH"
    download_path = rails_blob_path(waiver.document, disposition: "attachment")
    assert_select ".details-list dt", text: "Latest signed waiver"
    assert_select "button[aria-controls='profile-latest-waiver']", text: "Jun 1, 2026"
    assert_select ".profile-name h1 + .warning-status", text: "Non-member"
    assert_select "dialog#profile-latest-waiver" do
      assert_select "h2", "Signed waiver"
      assert_select ".waiver-document-header p", text: "#{waiver.version_label} · Signed June 1, 2026 6:15 PM PDT"
      assert_select "iframe.waiver-document-iframe[src='#{inline_path}']"
      assert_select "a[href='#{download_path}']", text: "Download Waiver"
    end
  end

  test "a signed waiver without a PDF shows the plain Pacific date only" do
    user = users(:sam)
    signup = create_campsite_signup!(campsite: campsites(:yosemite_a), user: user)
    travel_to Time.utc(2026, 6, 2, 1, 15) do
      attach_test_waiver_to(signup).waiver.document.detach
    end
    log_in_as user
    get profile_path
    assert_select ".profile-details dd", text: "Jun 1, 2026" do
      assert_select "a, button, dialog", count: 0
    end
    assert_select "a[href=?]", new_profile_waiver_path, count: 0
  end

  test "the latest signature stays visible across years and resets without changing trip eligibility" do
    travel_to Time.zone.local(2026, 12, 22, 12)
    signer = users(:sam)
    signup = create_campsite_signup!(campsite: campsites(:yosemite_a), user: signer)
    attach_test_waiver_to(signup)
    WaiverReset.issue!(users(:alex), 0)
    signing = WaiverSigning.new(user: signer, year: 2027)
    future = WaiverCreator.new(user: signer, signature: WaiverSignatureData.new(SIGNATURE_DATA_URL),
      acknowledged_at: Time.current, request: ActionDispatch::TestRequest.create,
      waiver_year: 2027, reference: signing.reference).create!
    log_in_as signer
    get profile_url
    assert_select "a[href=?]", new_profile_waiver_path, count: 0
    assert_select "button[aria-controls='profile-latest-waiver']", text: "Dec 22, 2026"
    assert_select "#profile-latest-waiver a[href=?]", rails_blob_path(future.document, disposition: "attachment")

    WaiverReset.issue!(users(:alex), WaiverReset.current_id)
    assert_nil signer.current_waiver_for_year(2027)
    travel_to Time.zone.local(2028, 1, 1, 12)
    log_in_as signer
    get profile_url
    assert_select "#profile-latest-waiver a[href=?]", rails_blob_path(future.document, disposition: "attachment")
    assert_select "a[href=?]", new_profile_waiver_path, count: 0
  end

  test "user can sign current waiver from profile" do
    log_in_as(users(:sam))

    assert_difference "Waiver.count", 1 do
      post profile_waiver_url, params: {
        waiver: {
          waiver_signature_data: SIGNATURE_DATA_URL,
          waiver_acknowledged_at: Time.current.iso8601
        }
      }
    end

    waiver = users(:sam).waivers.order(:created_at).last
    assert_redirected_to profile_url
    assert_equal Date.current.year, waiver.waiver_year
    assert waiver.annual_adult?
    assert waiver.document.attached?
    assert_equal "On belay! Your current waiver is signed.", flash[:notice]
  end

  test "profile inbox shows the five most recent help requests" do
    user = users(:alex)
    6.times do |index|
      HelpRequest.create!(
        user: user,
        reason: "site_issue",
        subject: "Profile inbox request #{index}",
        name: user.full_name,
        email: user.email,
        message: "Profile inbox request #{index}",
        created_at: index.days.ago
      )
    end
    HelpRequest.create!(
      user: users(:sam),
      reason: "other",
      subject: "Sam request",
      name: "Sam Lee",
      email: "sam@example.com",
      message: "Sam should not show"
    )
    log_in_as(user)

    get profile_url

    assert_response :success
    assert_select "h2", text: "Inbox"
    assert_select ".profile-inbox-table tbody tr", count: 5
    assert_select "td", text: /Report site issue/, count: 5
    assert_select "td", text: /Sam should not show/, count: 0
    assert_select "a[href='#{help_requests_path}']", text: "All Help Requests"
  end

  test "profile edit excludes club member control" do
    log_in_as(users(:alex))

    get edit_profile_url

    assert_response :success
    assert_select "body.profile-edit-page"
    assert_select ".background-image-caption", "Castle Valley, UT. Castleton Tower."
    assert_select "input[name='user[first_name]'][value='Alex']"
    assert_select "input[name='user[last_name]'][value='Rivera']"
    assert_select "input[name='user[email]'][value='alex@example.com']"
    assert_select "input[name='user[phone]'][value='555-0100']"
    assert_select ".password-visibility-field[data-controller='password-visibility']", count: 2
    assert_select "button.password-visibility-toggle[aria-label='Show password']", count: 2
    assert_select "input[type='password'][data-password-visibility-target='input']", count: 2
    assert_select "input[type='radio'][name='user[member]']", count: 0
    assert_select "fieldset.radio-field", count: 0
    assert_select "h2", text: "Account", count: 0
    assert_select ".profile-delete p.muted", "Delete your account if you want to be off belay."
    assert_select ".profile-editor > .panel-header a[href=?]", edit_profile_payout_destination_path, text: "Add reimbursement account"
    assert_select ".profile-editor form a[href=?]", edit_profile_payout_destination_path, count: 0
    assert_select "button", text: "Delete account"
    assert_select "dialog.confirmation-modal", text: /Are you sure you want to delete your account\?/
    assert_select "dialog.confirmation-modal", text: /Your trip history and reservations will stay on file/
    assert_select "label[for='confirmation_text']", text: /Type Delete Me to Confirm/
    assert_select "label[for='confirmation_text'] .required-marker", text: "*"
    assert_select "input[name='confirmation_text'][required]"
    assert_select "input[type='submit'][disabled]", value: "Delete account"
  end

  test "contact phone formatting leaves stored numbers untouched on unrelated edits" do
    user = users(:sam)
    log_in_as user
    [ "4155550123", "1-415-555-0123", "+1 (415) 555-0123", "415.555.0123", "415 555 0123" ].each do |raw|
      user.update!(phone: raw)
      get profile_path
      assert_select "head meta[name='format-detection'][content='telephone=no']", count: 1
      assert_select ".profile-details a[href^='tel:']", count: 0
      assert_select ".profile-details dd", "(415) 555-0123"
      get edit_profile_path
      assert_select "input[type=tel][name='user[phone]'][value=?]", "(415) 555-0123"
      patch profile_path, params: { user: { first_name: "Sam", phone: "(415) 555-0123" } }
      assert_redirected_to profile_path
      assert_equal raw, user.reload.phone
    end
    [ "+44 20 7946 0123", "020 7946 0123", "555-0199", "4155550123 ext 42" ].each do |raw|
      patch profile_path, params: { user: { phone: raw } }
      assert_equal raw, user.reload.phone
      get profile_path
      assert_select ".profile-details dd", raw
    end
    patch profile_path, params: { user: { phone: "" } }
    assert user.reload.phone.blank?
  end

  test "logged in user can update profile without changing member status" do
    log_in_as(users(:sam))

    patch profile_url, params: {
      user: {
        first_name: "Samuel",
        last_name: users(:sam).last_name,
        email: "samuel@example.com",
        phone: "555-0199",
        member: "1",
        password: "",
        password_confirmation: ""
      }
    }

    assert_redirected_to profile_url
    users(:sam).reload
    assert_equal "Samuel", users(:sam).first_name
    assert_equal "samuel@example.com", users(:sam).email
    assert_equal "555-0199", users(:sam).phone
    assert_not users(:sam).member?
  end

  test "delete account requires confirmation text" do
    log_in_as(users(:sam))

    assert_no_difference "User.count" do
      delete profile_url, params: { confirmation_text: "Delete" }
    end

    assert_redirected_to profile_url
    assert_equal "Type Delete Me to confirm account deletion.", flash[:alert]
  end

  test "user can delete account without losing trip history" do
    user = User.create!(first_name: "Temporary", last_name: "Member", email: "temporary@example.com", password: "password")
    signup = create_campsite_signup!(campsite: campsites(:yosemite_a), user: user)
    campsites(:yosemite_b).update!(registered_by: user)
    trips(:jtree).update!(campsite_coordinator: user)
    log_in_as(user)

    assert_difference "User.count", -1 do
      assert_no_difference "CampsiteSignup.count" do
        delete profile_url, params: { confirmation_text: "Delete Me" }
      end
    end

    assert_redirected_to root_url
    assert_equal "Your account was deleted.", flash[:notice]
    assert User.deleted.exists?(user.id)
    assert_equal user, signup.reload.user
    assert_equal user, campsites(:yosemite_b).reload.registered_by
    assert_nil trips(:jtree).reload.campsite_coordinator
  end

  test "logged out user is redirected from profile" do
    get profile_url

    assert_redirected_to new_session_url
  end

  private

  def log_in_as(user)
    post session_url, params: { email: user.email, password: "password" }
  end
end

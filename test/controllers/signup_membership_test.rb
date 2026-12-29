require "test_helper"

class SignupMembershipTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper
  include ActionMailer::TestHelper

  test "public creation signs in immediately and queues only a new account ID" do
    fields = { first_name: "Pat", last_name: "Rock", email: "  Pat@example.com ", password: "password",
               member: true, role_ids: [ roles(:trip_admin).id ], directory_membership_status: "matched" }
    assert_no_emails do
      post registration_path, params: { user: fields }
      assert_redirected_to trips_path
      user = User.find_by!(email: "pat@example.com")
      assert_enqueued_with job: SignupMembershipJob, args: [ user.id ]
      assert_not user.member?
      assert_empty user.roles
      assert_equal "pending", user.directory_membership_status
      get profile_path
      assert_response :success
      assert_no_enqueued_jobs do
        post registration_path, params: { user: fields }
        assert_response :unprocessable_entity
        patch profile_path, params: { user: { email: "other@example.com", member: true } }
      end
      assert_nil user.reload.directory_membership_status
      assert_not user.member?
    end
  end

  test "email group starts checked but respects opt-out on validation and missing checkbox submissions" do
    simulate_group_writes_enabled
    get new_registration_path
    assert_select "input#user_subscribe[checked]"
    attributes = { first_name: "Pat", last_name: "", email: "pat@example.org", password: "password" }
    assert_no_enqueued_jobs do
      post registration_path, params: { user: attributes }
      assert_response :unprocessable_entity
      assert_select "input#user_subscribe:not([checked])"
      post registration_path, params: { user: attributes.merge(subscribe: "1") }
      assert_select "input#user_subscribe[checked]"
    end
    post registration_path, params: { user: attributes.merge(last_name: "Rock", club_email_group_signup: "pending") }
    assert_nil User.find_by!(email: attributes[:email]).club_email_group_signup
  end

  test "disabled signup explains why the checkbox is unavailable and ignores a forced opt-in" do
    get new_registration_path
    assert_select "#club-email-note", /Google Groups writes are disabled/
    assert_select "input#user_subscribe[disabled]:not([checked])"
    post registration_path, params: { user: { first_name: "Jules", last_name: "Eichorn",
      email: "jules@example.org", password: "password", subscribe: "1" } }
    assert_redirected_to trips_path
    user = User.find_by!(email: "jules@example.org")
    assert_nil user.club_email_group_signup
    assert_equal "pending", user.directory_membership_status
  end

  test "admin can explicitly decline a pending membership" do
    log_in_as users(:alex)
    user = users(:sam)
    user.update_columns(member: false, directory_membership_status: "pending")
    patch admin_user_path(user), params: { user: { member: "0" } }
    assert_redirected_to admin_user_path(user)
    assert_nil user.reload.directory_membership_status
    assert_not user.member?
  end
end

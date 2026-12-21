require "test_helper"

class AccountRecoveriesControllerTest < ActionDispatch::IntegrationTest
  setup do
    @user = User.create!(first_name: "Original", last_name: "Climber", email: "original@example.com", password: "password")
    log_in_as @user
    @old_reset = @user.generate_password_reset_token!
    @user.soft_delete!
  end

  test "signup sends a single-use recovery link and ignores submitted profile and password" do
    assert_no_difference "User.with_deleted.count" do
      assert_emails 1 do
        post registration_path, params: { user: { email: " ORIGINAL@example.com ", first_name: "Other", password: "unverified" } }
      end
    end
    assert_redirected_to new_session_path
    assert_not User.exists?(@user.id)
    email = ActionMailer::Base.deliveries.last
    assert_equal [ @user.email ], email.to
    token = email.text_part.body.decoded[%r{/account_recoveries/([^/]+)/edit}, 1]
    assert token.present?
    get edit_account_recovery_path(token)
    assert_response :success
    assert_select "form[action=?]", account_recovery_path(token)
    patch account_recovery_path(token), params: { user: { password: "different", password_confirmation: "mismatch" } }
    assert_response :unprocessable_entity
    assert_not User.exists?(@user.id)
    patch account_recovery_path(token), params: { user: { password: "verified", password_confirmation: "verified" } }
    assert_redirected_to new_session_path
    user = User.find(@user.id)
    assert_equal "Original", user.first_name
    assert user.authenticate("verified")
    assert_not user.authenticate("unverified")
    assert_nil User.find_by_password_reset_token(@old_reset)
    get profile_path
    assert_redirected_to new_session_path
    user.soft_delete!
    patch account_recovery_path(token), params: { user: { password: "reuse", password_confirmation: "reuse" } }
    assert_redirected_to new_registration_path
    assert_not User.exists?(user.id)
  end

  test "deleted accounts reject login, reset and expired recovery links" do
    get profile_path
    assert_redirected_to new_session_path
    log_in_as @user
    assert_response :unprocessable_entity
    assert_no_emails { post password_resets_path, params: { email: @user.email } }
    token = @user.generate_token_for(:account_recovery)
    travel 61.minutes do
      get edit_account_recovery_path(token)
      assert_redirected_to new_registration_path
    end
    assert_not User.exists?(@user.id)
  end
end

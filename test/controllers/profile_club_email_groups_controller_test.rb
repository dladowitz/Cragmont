require "test_helper"

class ProfileClubEmailGroupsControllerTest < ActionDispatch::IntegrationTest
  setup do
    @user = users(:sam)
    @calls = []
    calls = @calls
    client = Object.new
    @state = state = { status: :unsubscribed }
    client.define_singleton_method(:status) { |_| state[:status] }
    client.define_singleton_method(:apply) do |email, add:|
      calls << [ email, add ]
      add ? :added : :removed
    end
    ClubEmailGroup.define_singleton_method(:new) { client }
  end

  teardown do
    ClubEmailGroup.singleton_class.remove_method(:new)
  end

  test "login required for both actions" do
    get profile_club_email_group_path
    assert_redirected_to new_session_path
    patch profile_path, params: { subscribed: "1", user: { first_name: "Test" } }
    assert_redirected_to new_session_path
    assert_empty @calls
  end

  test "profile choice cancels pending signup and cannot target a supplied account" do
    log_in_as @user
    @user.update_columns(club_email_group_signup: "pending")
    token = snapshot
    assert_select "input#subscribed[checked]"
    patch profile_path, params: { user: { first_name: @user.first_name }, subscription_snapshot: token, subscribed: "0",
      group: CccDirectoryClient::GROUP, user_id: users(:alex).id }
    assert_redirected_to profile_path
    assert_equal [ [ @user.email, false ] ], @calls
    assert_nil @user.reload.club_email_group_signup
    assert_not @user.member?
  end

  test "missing values, a different account, and changed addresses are rejected" do
    log_in_as @user
    token = snapshot
    save_choice(token, nil)
    assert_response :unprocessable_entity
    save_choice(nil, "1")
    assert_response :unprocessable_entity
    log_in_as users(:alex)
    save_choice(token, "1")
    assert_response :unprocessable_entity
    log_in_as @user
    @user.update!(email: "new@example.org")
    save_choice(token, "0")
    assert_response :unprocessable_entity
    assert_empty @calls
  end

  test "unchanged preference and invalid profiles cannot trigger a sync" do
    log_in_as @user
    token = snapshot
    save_choice(token, "0")
    assert_redirected_to profile_path
    save_choice(token, "1", first_name: "")
    assert_response :unprocessable_entity
    save_choice(token, "1", email: "new@example.org")
    assert_response :unprocessable_entity
    assert_includes response.body, "Save your email change first"
    assert_equal users(:sam).email, @user.reload.email
    assert_empty @calls
  end

  test "subscription changes apply only after a valid profile save" do
    log_in_as @user
    save_choice(snapshot, "1", first_name: "Pat")
    assert_redirected_to profile_path
    assert_equal "Pat", @user.reload.first_name
    assert_equal [ [ @user.email, true ] ], @calls
    assert_not @user.member?
  end

  test "profile is read only and protected entries cannot get an editable snapshot" do
    log_in_as @user
    { subscribed: "Subscribed", unsubscribed: "Not subscribed", owner: "In group (owner)",
      manager: "In group (manager)", disabled: "Google Groups writes are disabled", protected: "verify this address", failed: "couldn’t check" }.each do |state, label|
      @state[:status] = state
      get profile_club_email_group_path, headers: { "Turbo-Frame" => "club-email-group" }
      assert_select "turbo-frame#club-email-group", text: /#{Regexp.escape(label)}/
      assert_select "input", count: 0
      next if %i[subscribed unsubscribed].include?(state)

      get profile_club_email_group_path, headers: { "Turbo-Frame" => "edit-club-email-group" }
      assert_select "input", count: 0
    end
    assert_empty @calls
  end

  private

  def save_choice(token, value, attributes = { first_name: @user.first_name })
    patch profile_path, params: { user: attributes, subscription_snapshot: token, subscribed: value }
  end

  def snapshot
    get profile_club_email_group_path, headers: { "Turbo-Frame" => "edit-club-email-group" }
    assert_response :success
    css_select("input[name=subscription_snapshot]").first["value"]
  end
end

require "test_helper"

class Admin::UserEmailGroupsControllerTest < ActionDispatch::IntegrationTest
  setup do
    @admin = users(:alex)
    @user = users(:sam)
    @calls = []
    calls = @calls
    AdminEmailGroup.define_singleton_method(:new) do |name|
      client = Object.new
      client.define_singleton_method(:status) do |email|
        calls << [ :read, name, email ]
        name == "leaders" ? :subscribed : :unsubscribed
      end
      client.define_singleton_method(:apply) do |email, add:|
        calls << [ :write, name, email, add ]
        add ? :added : :removed
      end
      client
    end
    log_in_as @admin
  end

  teardown do
    AdminEmailGroup.singleton_class.remove_method(:new)
  end

  test "site and super admins see actual checkboxes and save only changes to this address" do
    %i[super_admin platform_admin].each do |role|
      @admin.roles = [ roles(role) ]
      get admin_user_path(@user)
      assert_select "#admin-email-groups", count: 0
      assert_select "#user-google-groups[src=?]", admin_user_email_groups_path(@user)
      get edit_admin_user_path(@user)
      assert_select "fieldset.user-google-groups > legend", "CCC Google Groups"
      assert_select "fieldset.user-form-roles-section > legend", "Cragmont site roles"
      assert_select "#admin-email-groups[src=?]", admin_user_email_groups_path(@user)
      token = snapshot
      assert_select "#groups_club_email:not([checked])"
      assert_select "#groups_leaders[checked]"
      assert_select "#groups_welcome_wagon:not([checked])"
      @calls.clear
      save(token, "1", "1")
      assert_equal [ [ :write, "welcome_wagon", @user.email, true ] ], @calls
      @calls.clear
      save(snapshot, "0", "0")
      assert_equal [ [ :write, "leaders", @user.email, false ] ], @calls.select { |call| call.first == :write }
      assert_not @user.reload.member?
      assert_empty @user.roles
      assert_empty CccGroupChange.where(user_id: @user.id)
    end
  end

  test "Everyone Email Group changes override signup and leave the other groups alone" do
    @user.update_columns(club_email_group_signup: "pending", directory_membership_status: "not_found")
    token = snapshot
    @calls.clear
    save(token, "0", "1", club_email: "1")
    assert_equal [ [ :write, "club_email", @user.email, true ] ], @calls
    assert_nil @user.reload.club_email_group_signup
    assert_not @user.member?
    assert_empty CccGroupChange.where(user_id: @user.id)
  end

  test "other admins and participants have no access including after permissions change" do
    token = snapshot
    @calls.clear
    [ :finance_admin, :trip_admin, :technical_admin, nil ].each do |role|
      @admin.roles = role ? [ roles(role) ] : []
      get admin_user_path(@user)
      assert_no_match "admin-email-groups", response.body
      assert_select "#user-google-groups", count: 0
      get admin_user_email_groups_path(@user), headers: { "Turbo-Frame" => "user-google-groups" }
      assert_response :redirect
      get edit_admin_user_path(@user)
      assert_response :redirect
      get admin_user_email_groups_path(@user), headers: { "Turbo-Frame" => "admin-email-groups" }
      assert_response :redirect
      save(token, "1", "0")
      assert_response :redirect
    end
    assert_empty @calls
  end

  test "unmodified, missing, forged and stale inputs never write" do
    token = snapshot
    @calls.clear
    save(token, "0", "1")
    save(token, "1", "0", members: "1")
    save("tampered", "1", "0")
    patch admin_user_path(@user), params: { user: { first_name: @user.first_name }, group_snapshot: token, groups: { welcome_wagon: "1" } }
    @user.update!(email: "different@example.org")
    save(token, "1", "0")
    assert_response :unprocessable_entity
    assert_empty @calls
  end

  test "group changes require a successful user save without a simultaneous email edit" do
    token = snapshot
    @calls.clear
    [ { email: "different@example.org" }, { first_name: "" } ].each do |fields|
      patch admin_user_path(@user), params: { user: fields, group_snapshot: token,
        groups: { welcome_wagon: "1", leaders: "1", club_email: "0" } }
      assert_response :unprocessable_entity
    end
    assert_empty @calls
    assert_equal "sam@example.com", @user.reload.email
  end

  test "read-only summary distinguishes none, partial results and unavailable lookups" do
    directory = Object.new
    CccMembersDirectory.define_singleton_method(:new) { directory }
    [
      [ { "Members" => :absent, "Leaders" => :absent }, "None" ],
      [ { "Members" => :matched, "Leaders" => :unavailable }, "Members Couldn’t confirm Leaders." ],
      [ { "Members" => :unavailable, "Leaders" => :unavailable }, "Memberships unavailable" ]
    ].each do |results, expected|
      directory.define_singleton_method(:memberships) { |_| results }
      get admin_user_email_groups_path(@user), headers: { "Turbo-Frame" => "user-google-groups" }
      assert_response :success
      assert_select "#user-google-groups", text: expected
      assert_select "input, form", count: 0
    end
  ensure
    CccMembersDirectory.singleton_class.remove_method(:new)
  end

  private

  def snapshot
    get admin_user_email_groups_path(@user), headers: { "Turbo-Frame" => "admin-email-groups" }
    assert_response :success
    css_select("input[name=group_snapshot]").first["value"]
  end

  def save(token, welcome, leaders, extra = {})
    patch admin_user_path(@user), params: { user: { first_name: @user.first_name }, email: @admin.email, group_snapshot: token,
      groups: { welcome_wagon: welcome, leaders: leaders, club_email: "0" }.merge(extra) }
  end
end

require "test_helper"

class Admin::CccGroupChangesTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper
  include ActionMailer::TestHelper

  setup do
    @admin = users(:alex)
    @user = users(:sam)
    log_in_as @admin
  end

  test "disabled changes stay local and never queue a later write" do
    assert_no_enqueued_jobs only: CccGroupChangeJob do
      save_member("true")
      assert_redirected_to admin_user_path(@user)
      assert @user.reload.member?
      assert_equal "disabled", CccGroupChange.last.status
    end
  end

  test "explicit transitions audit the actor and queue only change IDs after save" do
    simulate_group_writes_enabled
    assert_no_emails do
      assert_enqueued_jobs 1, only: CccGroupChangeJob do
        save_member("true")
        assert_redirected_to admin_user_path(@user)
      end
      change = CccGroupChange.last
      assert_enqueued_with job: CccGroupChangeJob, args: [ change.id ]
      assert_equal @admin.id, change.requested_by_id
      assert change.add_member?
      follow_redirect!
      assert_select ".warning-status", "Pending"
      assert_match "Requested by Alex Rivera", response.body
      assert_no_enqueued_jobs do
        save_member("1")
        save_member("false")
        assert_response :unprocessable_entity
        assert @user.reload.member?
      end
      save_member("false", confirm_group_removal: "yes")
      assert_redirected_to admin_user_path(@user)
      assert_equal "superseded", change.reload.status
      assert_not CccGroupChange.last.add_member?
      assert_not @user.reload.member?
      CccGroupChange.last.update!(status: "failed")
      follow_redirect!
      assert_select ".danger-status", "Sync failed"
      assert_select "summary", "Previous requests"
    end
  end

  test "reject stale, invalid, ambiguous and simultaneous email changes" do
    old_version = @user.updated_at.iso8601(6)
    @user.update!(email: "new@example.com")
    assert_no_difference "CccGroupChange.count" do
      save_member("true", user_version: old_version)
      assert_response :unprocessable_entity
      save_member("true", {}, email: "different@example.com")
      assert_response :unprocessable_entity
      save_member("true", {}, first_name: "")
      assert_response :unprocessable_entity
      save_member("arbitrary")
      assert_response :unprocessable_entity
      assert_not @user.reload.member?
    end
  end

  test "roles, unrelated changes, creation and profile submissions never request sync" do
    assert_no_difference "CccGroupChange.count" do
      save_member("false", {}, role_ids: [ roles(:trip_admin).id ])
      assert_redirected_to admin_user_path(@user)
      post admin_users_path, params: { user: { first_name: "New", last_name: "Person",
        password: "password", email: "sample@example.com", member: "true" } }
      assert_response :redirect
      patch profile_path, params: { user: { member: "false" } }
    end
  end

  test "an email edit dropping automatic membership never requests removal of either address" do
    @user.update_columns(member: true, directory_membership_status: "matched")
    assert_no_difference "CccGroupChange.count" do
      save_member("true", {}, email: "updated@example.com")
      assert_redirected_to admin_user_path(@user)
      assert_not @user.reload.member?
      assert_equal "updated@example.com", @user.email
    end
  end

  test "participant and finance-only admin cannot write or read the audit" do
    save_member("true")
    @admin.roles = [ roles(:finance_admin) ]
    get admin_user_path(@user)
    assert_response :success
    assert_select ".user-membership-history", count: 0
    assert_no_difference "CccGroupChange.count" do
      save_member("false", confirm_group_removal: "yes")
      assert @user.reload.member?
      @admin.roles.clear
      save_member("false", confirm_group_removal: "yes")
      assert @user.reload.member?
    end
  end

  private

  def save_member(value, extra = {}, fields = {})
    patch admin_user_path(@user), params: {
      user_version: @user.reload.updated_at.iso8601(6), user: fields.merge(member: value)
    }.merge(extra)
  end
end

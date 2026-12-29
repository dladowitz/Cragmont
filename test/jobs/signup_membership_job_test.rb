require "test_helper"

class SignupMembershipJobTest < ActiveJob::TestCase
  setup do
    @user = User.create!(first_name: "Pat", last_name: "Rock", email: "pat@example.com",
      password: "password", member: false, directory_membership_status: "pending")
  end

  test "match grants membership only once and an email change drops the automatic grant" do
    check { :matched }
    assert @user.reload.member?
    assert_empty @user.roles
    check { flunk "already processed" }
    @user.update!(email: "new@example.com")
    assert_not @user.reload.member?
    assert_nil @user.directory_membership_status
  end

  test "nonmatches stay participants and do not retry" do
    assert_no_enqueued_jobs { check { :not_found } }
    assert_equal "not_found", @user.reload.directory_membership_status
    assert_not @user.member?
  end

  test "two retries then unavailable without a grant" do
    [ 1, 2 ].each do |execution|
      assert_enqueued_with(job: SignupMembershipJob, args: [ @user.id ]) { check(execution) { :unavailable } }
    end
    assert_no_enqueued_jobs { check(3) { :unavailable } }
    assert_equal "unavailable", @user.reload.directory_membership_status
    assert_not @user.member?
    check { flunk "exhausted" }
  end

  test "address change during lookup and subsequent retry cannot promote even after changing back" do
    original = @user.email
    check do
      @user.update!(email: "other@example.com")
      @user.update!(email: original)
      :matched
    end
    assert_not @user.reload.member?
    check { flunk "stale" }
  end

  test "manual decisions take precedence and legacy users are not queried" do
    check do
      @user.update!(member: true)
      @user.update!(member: false)
      :matched
    end
    assert_not @user.reload.member?
    @user = users(:sam)
    check { flunk "legacy user" }
  end

  test "deleted accounts cannot be promoted" do
    check do
      @user.soft_delete!
      :matched
    end
    assert_not User.with_deleted.find(@user.id).member?
  end

  test "only an explicit opt-in and a missing member key queue discussion group signup" do
    @user.update_columns(club_email_group_signup: "requested")
    assert_enqueued_with(job: ClubEmailGroupSignupJob, args: [ @user.id ]) { check { :absent } }
    assert_equal "pending", @user.reload.club_email_group_signup
    assert_equal "not_found", @user.directory_membership_status
    assert_not @user.member?
    assert_no_enqueued_jobs { check { flunk "duplicate lookup" } }
  end

  test "member, ambiguous response, missing opt-in and concurrent opt-out skip enrollment" do
    assert_no_enqueued_jobs do
      check { :absent }
      [ :not_found, :unavailable, :matched ].each do |result|
        @user.update_columns(club_email_group_signup: "requested", directory_membership_status: "pending")
        check(3) { result }
        assert_nil @user.reload.club_email_group_signup
      end
      @user.update_columns(club_email_group_signup: "requested", directory_membership_status: "pending", member: false)
      check do
        @user.update_columns(club_email_group_signup: nil)
        :absent
      end
      assert_nil @user.reload.club_email_group_signup
    end
  end

  private

  def check(execution = 1, &result)
    client = Object.new
    client.define_singleton_method(:lookup) { |email| result.call(email) }
    job = SignupMembershipJob.new(@user.id)
    job.executions = execution - 1
    job.define_singleton_method(:directory) { client }
    job.perform_now
  end
end

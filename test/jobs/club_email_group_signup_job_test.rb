require "test_helper"

class ClubEmailGroupSignupJobTest < ActiveJob::TestCase
  setup do
    @user = User.create!(first_name: "Pat", last_name: "Rock", password: "password", email: "pat@example.org",
      directory_membership_status: "not_found", club_email_group_signup: "pending", member: false)
    @calls = []
  end

  test "a successful request runs once and never changes membership" do
    perform(:added)
    perform(:added)
    assert_equal [ [ @user.email, true ] ], @calls
    assert_equal "completed", @user.reload.club_email_group_signup
    assert_not @user.member?
  end

  test "opt-out after a transient error prevents a queued retry" do
    assert_enqueued_with(job: ClubEmailGroupSignupJob, args: [ @user.id ]) { perform(:retry) }
    @user.update_columns(club_email_group_signup: nil)
    perform(:added)
    assert_equal 1, @calls.size
  end

  test "stale lookups, changed addresses, club membership, deletion and expired jobs cannot enroll" do
    @user.update_columns(directory_membership_status: "unavailable")
    perform(:added)
    @user.update_columns(directory_membership_status: "not_found", club_email_group_signup: "pending")
    @user.update!(email: "changed@example.org")
    @user.update!(email: "pat@example.org")
    perform(:added)
    @user.update_columns(directory_membership_status: "not_found", club_email_group_signup: "pending", member: true)
    perform(:added)
    @user.update_columns(member: false, club_email_group_signup: "pending", created_at: 1.hour.ago)
    perform(:added)
    @user.update_columns(club_email_group_signup: "pending", created_at: Time.current)
    @user.soft_delete!
    perform(:added)
    assert_empty @calls
  end

  private

  def perform(result)
    calls = @calls
    client = Object.new
    client.define_singleton_method(:apply) { |email, add:| calls << [ email, add ]; result }
    job = ClubEmailGroupSignupJob.new(@user.id)
    job.define_singleton_method(:group) { client }
    job.perform_now
  end
end

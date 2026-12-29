require "test_helper"

class CccGroupChangeJobTest < ActiveJob::TestCase
  setup do
    simulate_group_writes_enabled
    @user = users(:sam)
    @admin = users(:alex)
    @calls = []
    @add = decide(true)
    clear_enqueued_jobs
  end

  test "one insert and one removal despite duplicate delivery" do
    perform(@add, :added)
    perform(@add, :added)
    removal = decide(false)
    perform(removal, :removed)
    perform(removal, :removed)
    assert_equal [ [ @user.email, true ], [ @user.email, false ] ], @calls
    assert_equal "removed", removal.reload.status
    assert_equal "added", @add.reload.status
  end

  test "retry stops after three attempts and preserves local membership" do
    2.times do
      assert_enqueued_with(job: CccGroupChangeJob, args: [ @add.id ]) { perform(@add, :retry) }
      assert_equal "pending", @add.reload.status
    end
    assert_no_enqueued_jobs { perform(@add, :retry) }
    assert_equal "failed", @add.reload.status
    assert_equal 3, @add.attempts
    assert @user.reload.member?
  end

  test "rapid reversal followed by a recheck cancels both stale jobs including removal retries" do
    removal = decide(false)
    perform(removal, :retry)
    newest = decide(true)
    perform(removal, :removed)
    perform(@add, :added)
    perform(newest, :already_present)
    assert_equal "superseded", @add.reload.status
    assert_equal "superseded", removal.reload.status
    assert_equal [ false, true ], @calls.map(&:last)
  end

  test "never use a replacement address even after the old address is restored" do
    original = @user.email
    @user.update!(email: "other@example.com")
    @user.update!(email: original)
    perform(@add, :added)
    removal = decide(false)
    @user.update_column(:email, "different@example.com")
    perform(removal, :removed)
    assert_empty @calls
  end

  test "deleted user, expired change or lost admin authority cannot write" do
    travel 16.minutes do
      perform(@add, :added)
    end
    removal = decide(false)
    @admin.roles.clear
    perform(removal, :removed)
    @admin.roles << roles(:super_admin)
    latest = decide(true)
    @user.soft_delete!
    perform(latest, :added)
    assert_empty @calls
  end

  test "rolled back request has no job or audit entry" do
    assert_no_enqueued_jobs do
      User.transaction(requires_new: true) do
        decide(false)
        raise ActiveRecord::Rollback
      end
    end
    assert_equal [ @add.id ], CccGroupChange.pending.ids
  end

  private

  def decide(member)
    @user.update!(member: member)
    CccGroupChange.record!(@user, @admin)
  end

  def perform(change, outcome)
    calls = @calls
    writer = Object.new
    writer.define_singleton_method(:apply) do |email, add:|
      calls << [ email, add ]
      outcome
    end
    job = CccGroupChangeJob.new(change.id)
    job.define_singleton_method(:writer) { writer }
    job.perform_now
  end
end

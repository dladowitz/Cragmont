require "test_helper"

class DatabaseStorageCheckJobTest < ActiveJob::TestCase
  include ActionMailer::TestHelper

  setup do
    assert_equal :test, DatabaseStorageMailer.delivery_method
    @original_measure = DatabaseStorage.method(:measure)
    @admin = users(:alex)
    users(:sam).roles << roles(:technical_admin)
  end

  teardown do
    DatabaseStorage.define_singleton_method(:measure, @original_measure)
  end

  test "the threshold is strict including a one-byte difference and an unavailable reading" do
    [ nil, 749_999_999, 750_000_000 ].each do |used|
      measure(used)
      assert_no_emails { DatabaseStorageCheckJob.perform_now }
    end
    measure(750_000_001)
    assert_emails(1) { DatabaseStorageCheckJob.perform_now }
    message = ActionMailer::Base.deliveries.last
    assert_equal [ @admin.email ], message.to
    text = message.text_part.body.decoded
    assert_includes text, "750,000,001 bytes"
    assert_includes text, "1,000,000,000 bytes"
    assert_includes text, "just over 75%"
    destination = "http://example.com/admin/memory#storage"
    assert_includes text, destination
    assert_includes text, "Site Admin"
    assert_includes message.html_part.body.decoded, "Site Admin"
    assert Nokogiri::HTML(message.html_part.body.decoded).at_css("a[href='#{destination}']")
  end

  test "manual and scheduled checks share a daily limit even across recovery and Pacific midnight" do
    runner = ManualJobRun.new(JobSchedule.for("check_database_storage"), cache: ActiveSupport::Cache::MemoryStore.new)
    travel_to Time.utc(2026, 7, 2, 6, 45) do
      measure(800, 1000)
      assert_emails(1) { perform_enqueued_jobs { assert_nil runner.enqueue } }
      assert_equal Date.new(2026, 7, 1), DatabaseStorageAlert.sole.last_sent_on
      measure(750, 1000)
      assert_no_emails { DatabaseStorageCheckJob.perform_now }
      measure(825, 1000)
      assert_no_emails { DatabaseStorageCheckJob.perform_now }
      assign_role(users(:sam), :super_admin)
      assert_emails(1) { DatabaseStorageCheckJob.perform_now }
      assert_equal [ users(:sam).email ], ActionMailer::Base.deliveries.last.to
    end
    travel_to Time.utc(2026, 7, 2, 7) do
      assert_emails(2) { DatabaseStorageCheckJob.perform_now }
      assert_no_emails { perform_enqueued_jobs { assert_nil runner.enqueue } }
    end
  end

  test "only current super admins with email receive separate messages and a failed delivery can retry" do
    second = assign_role(users(:sam), :super_admin)
    assign_role(User.create!(first_name: "Site", last_name: "Manager", password: "password"), :super_admin)
    finance = User.create!(first_name: "Finance", last_name: "Admin", password: "password", email: "finance@example.test")
    assign_role(finance, :finance_admin)
    assign_role(finance, :trip_admin)
    measure(820, 1000)
    original = DatabaseStorageMailer.method(:warning)
    failed_id = @admin.id
    DatabaseStorageMailer.define_singleton_method(:warning) do |user, storage|
      raise IOError, "synthetic delivery failure" if user.id == failed_id

      original.call(user, storage)
    end
    assert_emails(1) { assert_raises(IOError) { DatabaseStorageCheckJob.perform_now } }
    assert_equal [ second.email ], ActionMailer::Base.deliveries.last.to
    failed_id = nil
    assert_emails(1) { DatabaseStorageCheckJob.perform_now }
    assert_equal [ @admin.email ], ActionMailer::Base.deliveries.last.to
    assert_no_emails { DatabaseStorageCheckJob.perform_now }
  ensure
    DatabaseStorageMailer.singleton_class.remove_method(:warning) if original
  end

  private

  def measure(used, limit = nil)
    DatabaseStorage.define_singleton_method(:measure) { DatabaseStorage.new(used, 0, limit) }
  end
end

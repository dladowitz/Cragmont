require "test_helper"

class ClubEmailGroupTest < ActiveSupport::TestCase
  PATH = "/admin/directory/v1/groups/cragmontclimbingclub@cragmontclimbingclub.org/members"
  EMAIL = "pat@example.org"
  ENTRY = { id: "123", type: "USER", role: "MEMBER", email: EMAIL, etag: "revision" }.freeze

  setup do
    @group = ClubEmailGroup.new(env: {
      "CCC_GROUP_WRITES_ENABLED" => "true", "CCC_GROUP_WRITER_JSON" => "dummy", "CCC_GROUP_WRITER_SUBJECT" => "dummy"
    })
    @group.define_singleton_method(:access_token) { "dummy" }
    @stubs = Faraday::Adapter::Test::Stubs.new
    @group.send(:directory_http).adapter :test, @stubs
  end

  test "subscribing and leaving use only the discussion group, including the initial lookup" do
    missing = { error: { errors: [ { reason: "notFound", message: "Resource Not Found: memberKey" } ] } }
    2.times { lookup(404, missing) }
    2.times { lookup(200, ENTRY) }
    @stubs.post(PATH) do |env|
      assert_equal({ "email" => EMAIL, "role" => "MEMBER" }, JSON.parse(env.body))
      [ 200, {}, ENTRY.to_json ]
    end
    @stubs.delete("#{PATH}/123") do |env|
      assert_equal "revision", env.request_headers["If-Match"]
      [ 204, {}, "" ]
    end
    assert_equal :unsubscribed, @group.status(EMAIL)
    assert_equal :added, @group.apply(EMAIL, add: true)
    assert_equal :subscribed, @group.status(EMAIL)
    assert_equal :removed, @group.apply(EMAIL, add: false)
    @stubs.verify_stubbed_calls
  end

  test "only exact owner and manager addresses show their role and neither can be changed" do
    %w[OWNER MANAGER].each do |role|
      3.times { lookup(200, ENTRY.merge(role: role)) }
      assert_equal role.downcase.to_sym, @group.status(EMAIL)
      assert_equal :protected, @group.apply(EMAIL, add: false)
      assert_equal :protected, @group.apply(EMAIL, add: true)
      lookup(200, ENTRY.merge(role: role, email: "alias@example.org"))
      assert_equal :protected, @group.status(EMAIL)
    end
    @stubs.verify_stubbed_calls
  end

  test "aliases and privileged entries cannot be removed and errors do not appear as unsubscribed" do
    [ ENTRY.merge(email: "another@example.com"), ENTRY.merge(role: "OWNER"), ENTRY.merge(role: "MANAGER") ].each do |entry|
      lookup(200, entry)
      assert_equal :protected, @group.apply(EMAIL, add: false)
    end
    lookup(503, {})
    assert_equal :retry, @group.status(EMAIL)
    @stubs.verify_stubbed_calls
  end

  private

  def lookup(code, data)
    @stubs.get("#{PATH}/pat%40example.org") { [ code, {}, data.to_json ] }
  end
end

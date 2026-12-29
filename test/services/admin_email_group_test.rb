require "test_helper"

class AdminEmailGroupTest < ActiveSupport::TestCase
  test "only the three fixed admin groups can be selected" do
    [ "members", "club", "unknown", "../groups/other", "leaders@cragmontclimbingclub.org" ].each do |name|
      assert_raises(KeyError) { AdminEmailGroup.new(name, env: {}) }
    end
    { "club_email" => "cragmontclimbingclub", "welcome_wagon" => "welcomewagon", "leaders" => "leaders" }.each do |name, mailbox|
      group = AdminEmailGroup.new(name, env: {
        "CCC_GROUP_WRITES_ENABLED" => "true", "CCC_GROUP_WRITER_JSON" => "dummy", "CCC_GROUP_WRITER_SUBJECT" => "dummy"
      })
      group.define_singleton_method(:access_token) { "dummy" }
      path = "/admin/directory/v1/groups/#{mailbox}@cragmontclimbingclub.org/members"
      stubs = Faraday::Adapter::Test::Stubs.new
      group.send(:directory_http).adapter :test, stubs
      email = "pat@example.org"
      entry = { type: "USER", role: "MEMBER", id: "test", email: email, etag: "revision" }
      stubs.get("#{path}/pat%40example.org") do
        [ 404, {}, { error: { errors: [ { reason: "notFound", message: "Resource Not Found: memberKey" } ] } }.to_json ]
      end
      stubs.post(path) { [ 200, {}, entry.to_json ] }
      stubs.get("#{path}/pat%40example.org") { [ 200, {}, entry.to_json ] }
      stubs.delete("#{path}/test") { [ 204, {}, "" ] }
      assert_equal :added, group.apply(email, add: true)
      assert_equal :removed, group.apply(email, add: false)
      stubs.verify_stubbed_calls
    end
  end
end

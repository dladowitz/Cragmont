require "test_helper"

class CccMembersDirectoryTest < ActiveSupport::TestCase
  EMAIL = "a+b@example.com"
  ACTIVE = { email: EMAIL, type: "USER", status: "ACTIVE" }.freeze

  test "delegated read-only token and exact direct member GET with no listing" do
    key = OpenSSL::PKey::RSA.generate(2048)
    json = { type: "service_account", project_id: "sample", private_key: key.to_pem,
             client_email: "lookup@example.com" }.to_json
    client = CccMembersDirectory.new(key: json, subject: "reader@example.com")
    stubs = Faraday::Adapter::Test::Stubs.new
    stubs.post("https://oauth2.googleapis.com/token") do |env|
      assertion = URI.decode_www_form(env.body).to_h.fetch("assertion")
      claims = JWT.decode(assertion, key.public_key, true, algorithm: "RS256").first
      assert_equal "reader@example.com", claims["sub"]
      assert_equal "https://www.googleapis.com/auth/admin.directory.group.member.readonly", claims["scope"]
      [ 200, { "Content-Type" => "application/json" }, { access_token: "sample", expires_in: 3600 }.to_json ]
    end
    stubs.get("https://admin.googleapis.com/admin/directory/v1/groups/members@cragmontclimbingclub.org/members/a%2Bb%40example.com") do |env|
      assert_equal "Bearer sample", env.request_headers["Authorization"]
      assert_equal "email,type,status", env.params["fields"]
      [ 200, {}, ACTIVE.merge(email: EMAIL.upcase).to_json ]
    end
    client.send(:directory_http).adapter :test, stubs
    assert_equal :matched, client.lookup(EMAIL)
    stubs.verify_stubbed_calls
  end

  test "deny aliases, non-users, inactive, missing and unexpected responses" do
    assert_equal :not_found, lookup(404)
    assert_equal :not_found, lookup(200, ACTIVE.merge(email: "different@example.com"))
    assert_equal :not_found, lookup(200, ACTIVE.merge(type: "GROUP"))
    assert_equal :not_found, lookup(200, ACTIVE.merge(status: "SUSPENDED"))
    assert_equal :unavailable, lookup(200, {})
    assert_equal :unavailable, lookup(200, ACTIVE.except(:status))
    [ 401, 403, 429, 500 ].each { |status| assert_equal :unavailable, lookup(status) }
    assert_equal :unavailable, lookup(nil)
    assert_equal :unavailable, CccMembersDirectory.new(key: nil, subject: nil).lookup(EMAIL)
    assert_equal :unavailable, CccMembersDirectory.new(key: "invalid", subject: "reader").lookup(EMAIL)
    assert_equal :not_found, CccMembersDirectory.new(key: nil).lookup("../another/group")
  end

  test "only member-specific misses allow the optional signup" do
    assert_equal :absent, lookup(404, error: { errors: [ { reason: "notFound", message: "Resource Not Found: memberKey" } ] })
    assert_equal :absent, lookup(400, error: { errors: [ { reason: "required", message: "Missing required field: memberKey" } ] })
    assert_equal :not_found, lookup(404, error: { errors: [ { reason: "notFound", message: "Resource Not Found: groupKey" } ] })
    assert_equal :unavailable, lookup(400)
  end

  test "summary checks only the saved address in four fixed groups using one read-only token" do
    client = CccMembersDirectory.new(key: "sample", subject: "reader")
    tokens = []
    client.define_singleton_method(:access_token) { tokens << true; "sample" }
    stubs = Faraday::Adapter::Test::Stubs.new
    %w[members cragmontclimbingclub welcomewagon leaders].each do |name|
      stubs.get("/admin/directory/v1/groups/#{name}@cragmontclimbingclub.org/members/a%2Bb%40example.com") do
        [ 200, {}, ACTIVE.to_json ]
      end
    end
    client.send(:directory_http).adapter :test, stubs
    assert_equal({ "Members" => :matched, "Everyone Email Group" => :matched,
      "Welcome Wagon" => :matched, "Leaders" => :matched }, client.memberships(EMAIL))
    assert_equal 1, tokens.size
    stubs.verify_stubbed_calls
  end

  private

  def lookup(status, entry = {})
    client = CccMembersDirectory.new(key: "sample", subject: "reader")
    client.define_singleton_method(:access_token) { "sample" }
    client.send(:directory_http).adapter :test do |stub|
      stub.get(/members/) do
        raise Faraday::TimeoutError unless status
        [ status, {}, entry.to_json ]
      end
    end
    client.lookup(EMAIL)
  end
end

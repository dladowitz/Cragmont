require "test_helper"
require "faraday"

class CccGroupWriterTest < ActiveSupport::TestCase
  EMAIL = "example+test@example.org"
  MEMBER = { type: "USER", role: "MEMBER", email: EMAIL.upcase, id: "1234", etag: '"revision"' }.freeze
  PATH = "/admin/directory/v1/groups/members@cragmontclimbingclub.org/members"
  MISSING = { error: { errors: [ { reason: "notFound", message: "Resource Not Found: memberKey" } ] } }.freeze

  WRITER_ENV = {
    "CCC_GROUP_WRITES_ENABLED" => "true", "CCC_GROUP_WRITER_JSON" => "synthetic",
    "CCC_GROUP_WRITER_SUBJECT" => "writer@example.org"
  }.freeze
  DIRECTORY_ENV = {
    "CCC_DIRECTORY_SERVICE_ACCOUNT_JSON" => "synthetic", "CCC_DIRECTORY_SUBJECT" => "reader@example.org"
  }.freeze

  setup do
    @requests = []
    @stubs = Faraday::Adapter::Test::Stubs.new
    @client = CccGroupWriter.new(env: WRITER_ENV)
    @client.define_singleton_method(:access_token) { "synthetic" }
    @client.send(:directory_http).adapter :test, @stubs
  end

  test "development and staging block every group even with the production write flag" do
    original = Rails.method(:env)
    %w[development staging].each do |environment|
      Rails.define_singleton_method(:env) { ActiveSupport::StringInquirer.new(environment) }
      shared = DIRECTORY_ENV.merge("CCC_GROUP_WRITES_ENABLED" => "true", "CCC_GROUP_REUSE_DIRECTORY_CREDENTIALS" => "true")
      [ WRITER_ENV, shared ].each do |settings|
        writers = [ CccGroupWriter.new(env: settings), ClubEmailGroup.new(env: settings) ]
        writers.concat(AdminEmailGroup::GROUPS.keys.map { |name| AdminEmailGroup.new(name, env: settings) })
        writers.each do |writer|
          writer.define_singleton_method(:access_token) { raise "Unexpected Google access" }
          assert_equal :disabled, writer.apply(EMAIL, add: true)
          assert_equal :disabled, writer.apply(EMAIL, add: false)
        end
      end
    end
  ensure
    Rails.define_singleton_method(:env, original)
  end

  test "writer is separately gated and rejects missing or invalid addresses" do
    [ nil, "TRUE", "false", "1" ].each do |flag|
      client = CccGroupWriter.new(env: WRITER_ENV.merge("CCC_GROUP_WRITES_ENABLED" => flag))
      client.define_singleton_method(:access_token) { flunk }
      assert_equal :disabled, client.apply(EMAIL, add: false)
    end
    assert_equal :disabled, CccGroupWriter.new(env: { "CCC_GROUP_WRITES_ENABLED" => "true" }).apply(EMAIL, add: true)
    assert_equal :invalid_address, @client.apply(nil, add: false)
    assert_equal :invalid_address, @client.apply("bad/address", add: true)
  end

  test "sharing needs both switches and never combines credentials from different accounts" do
    shared = DIRECTORY_ENV.merge("CCC_GROUP_REUSE_DIRECTORY_CREDENTIALS" => "true")
    assert_equal :disabled, CccGroupWriter.new(env: shared).apply(EMAIL, add: true)
    [ nil, "false", "TRUE", "1" ].each do |flag|
      env = DIRECTORY_ENV.merge("CCC_GROUP_REUSE_DIRECTORY_CREDENTIALS" => flag, "CCC_GROUP_WRITES_ENABLED" => "true")
      assert_equal :disabled, CccGroupWriter.new(env: env).apply(EMAIL, add: false)
    end
    DIRECTORY_ENV.each_key do |missing|
      env = WRITER_ENV.merge(shared.except(missing))
      assert_equal :disabled, CccGroupWriter.new(env: env).apply(EMAIL, add: true)
    end
  end

  test "dedicated credential uses group member scope and an existing user is unchanged" do
    verify_writer_identity(WRITER_ENV.merge(DIRECTORY_ENV), "CCC_GROUP_WRITER_JSON", "writer@example.org")
  end

  test "shared credential uses the directory bot with the membership write scope" do
    env = DIRECTORY_ENV.merge("CCC_GROUP_REUSE_DIRECTORY_CREDENTIALS" => "true", "CCC_GROUP_WRITES_ENABLED" => "true")
    verify_writer_identity(env, "CCC_DIRECTORY_SERVICE_ACCOUNT_JSON", "reader@example.org")
  end

  test "only a definite member miss permits an insert or already absent result" do
    lookup(404, MISSING)
    @stubs.post(PATH) do |env|
      assert_equal({ "email" => EMAIL, "role" => "MEMBER" }, JSON.parse(env.body))
      assert_equal "Bearer synthetic", env.request_headers["Authorization"]
      @requests << :post
      [ 200, {}, MEMBER.to_json ]
    end
    assert_equal :already_absent, @client.apply(EMAIL, add: false)
    assert_empty @requests
    assert_equal :added, @client.apply(EMAIL, add: true)
    assert_equal [ :post ], @requests
  end

  test "Google can report a missing memberKey for a new address even when the email is in the URL" do
    lookup(400, error: { errors: [ { reason: "required", message: "Missing required field: memberKey" } ] })
    @stubs.post(PATH) do |env|
      assert_equal({ "email" => EMAIL, "role" => "MEMBER" }, JSON.parse(env.body))
      @requests << :post
      [ 200, {}, MEMBER.to_json ]
    end

    assert_equal :failed, @client.apply(EMAIL, add: false)
    assert_empty @requests
    assert_equal :added, @client.apply(EMAIL, add: true)
    assert_equal [ :post ], @requests
    @stubs.verify_stubbed_calls
  end

  test "unrelated or ambiguous bad requests cannot lead to inserts" do
    required = { reason: "required", message: "Missing required field: memberKey" }
    @stubs.post(PATH) do
      @requests << :post
      [ 400, {}, "{}" ]
    end
    [ [ required.merge(reason: "invalid") ], [ required.merge(message: "Missing required field: groupKey") ],
      [ required, { reason: "invalid" } ], [] ].each do |errors|
      lookup(400, error: { errors: errors })
      assert_equal :failed, @client.apply(EMAIL, add: true)
    end
    assert_empty @requests
  end

  test "delete only by the returned immutable user ID with a version condition" do
    lookup(200, MEMBER)
    @stubs.delete("#{PATH}/1234") do |env|
      assert_equal MEMBER[:etag], env.request_headers["If-Match"]
      assert_equal "Bearer synthetic", env.request_headers["Authorization"]
      [ 204, {}, "" ]
    end
    assert_equal :removed, @client.apply(EMAIL, add: false)
    @stubs.verify_stubbed_calls
  end

  test "no modifications for owners managers groups aliases and malformed records" do
    [ { role: "OWNER" }, { role: "MANAGER" }, { type: "GROUP" }, { email: "alias@example.org" },
      { role: nil } ].each do |override|
      2.times { lookup(200, MEMBER.merge(override)) }
      [ true, false ].each { |add| assert_equal :protected, @client.apply(EMAIL, add: add) }
    end
    [ { id: nil }, { etag: nil }, { id: "../unsafe" } ].each do |override|
      lookup(200, MEMBER.merge(override))
      assert_equal :protected, @client.apply(EMAIL, add: false)
    end
    @stubs.verify_stubbed_calls
  end

  test "unavailable or ambiguous lookup never means absent" do
    [ 403, 404, 401, 429, 503 ].each do |code|
      [ true, false ].each do |add|
        lookup(code, error: { errors: [ { reason: "notFound", message: "Resource Not Found: groupKey" } ] })
        assert_equal code >= 429 ? :retry : :failed, @client.apply(EMAIL, add: add)
      end
    end
    @stubs.get(/members/) { raise Faraday::TimeoutError }
    assert_equal :retry, @client.apply(EMAIL, add: false)
    @stubs.verify_stubbed_calls
  end

  test "insert conflict and concurrent role change both require a fresh lookup" do
    lookup(404, MISSING)
    @stubs.post(PATH) { [ 409, {}, "" ] }
    assert_equal :retry, @client.apply(EMAIL, add: true)
    lookup(200, MEMBER)
    @stubs.delete("#{PATH}/1234") { [ 412, {}, "" ] }
    assert_equal :retry, @client.apply(EMAIL, add: false)
    lookup(200, MEMBER.merge(role: "OWNER"))
    assert_equal :protected, @client.apply(EMAIL, add: false)
  end

  private

  def verify_writer_identity(settings, key_name, expected_subject)
    key = OpenSSL::PKey::RSA.generate(2048)
    json = { type: "service_account", project_id: "sample", private_key: key.to_pem,
             client_email: "automation@example.org" }.to_json
    @client = CccGroupWriter.new(env: settings.merge(key_name => json))
    @client.send(:directory_http).adapter :test, @stubs
    @stubs.post("https://oauth2.googleapis.com/token") do |env|
      assertion = URI.decode_www_form(env.body).to_h.fetch("assertion")
      claims = JWT.decode(assertion, key.public_key, true, algorithm: "RS256").first
      assert_equal expected_subject, claims["sub"]
      assert_equal "https://www.googleapis.com/auth/admin.directory.group.member", claims["scope"]
      [ 200, { "Content-Type" => "application/json" }, { access_token: "synthetic", expires_in: 3600 }.to_json ]
    end
    lookup(200, MEMBER)
    assert_equal :already_present, @client.apply(EMAIL, add: true)
    @stubs.verify_stubbed_calls
  end

  def lookup(code, data)
    @stubs.get("https://admin.googleapis.com#{PATH}/example%2Btest%40example.org") do |env|
      assert_equal "Bearer synthetic", env.request_headers["Authorization"]
      [ code, {}, data.to_json ]
    end
  end
end

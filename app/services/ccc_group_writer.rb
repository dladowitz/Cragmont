class CccGroupWriter < CccDirectoryClient
  SCOPE = "https://www.googleapis.com/auth/admin.directory.group.member"

  def self.writes_enabled?
    new.enabled?
  end

  def enabled?
    @enabled && @key.present? && @subject.present?
  end

  def initialize(env: ENV)
    # Tests inject simulated credentials. Never use inherited live settings outside production.
    allow_writes = Rails.env.production? || (Rails.env.test? && !env.equal?(ENV))
    @enabled = allow_writes && env["CCC_GROUP_WRITES_ENABLED"] == "true"
    if env["CCC_GROUP_REUSE_DIRECTORY_CREDENTIALS"] == "true"
      @key = env["CCC_DIRECTORY_SERVICE_ACCOUNT_JSON"]
      @subject = env["CCC_DIRECTORY_SUBJECT"]
    else
      @key = env["CCC_GROUP_WRITER_JSON"]
      @subject = env["CCC_GROUP_WRITER_SUBJECT"]
    end
  end

  def status(email)
    with_member(email) do |state, entry|
      if state == :present
        { "OWNER" => :owner, "MANAGER" => :manager, "MEMBER" => :subscribed }.fetch(entry["role"], :protected)
      else
        :unsubscribed
      end
    end
  end

  def apply(email, add:)
    with_member(email) do |state, entry, headers|
      if state == :present
        next :protected unless regular_member?(entry, email)

        add ? :already_present : remove(entry, headers)
      elsif add
        insert(email, headers)
      else
        state == :missing ? :already_absent : :failed
      end
    end
  end

  private

  def members_path
    self.class::MEMBERS_PATH
  end

  def with_member(email)
    return :invalid_address unless email.present? && email.bytesize <= 254 && URI::MailTo::EMAIL_REGEXP.match?(email)
    return :disabled unless enabled?

    token = access_token
    return :failed if token.blank?

    headers = { "Authorization" => "Bearer #{token}" }
    response = directory_http.get("#{members_path}/#{ERB::Util.url_encode(email)}", { fields: "id,email,type,role,etag" }, headers)
    return yield(:missing, nil, headers) if missing_member?(response, email)
    return yield(:unknown, nil, headers) if unrecognized_member_key?(response)
    return failure(response) unless response.status == 200

    entry = JSON.parse(response.body)
    return :protected unless exact_user?(entry, email)

    yield(:present, entry, headers)
  rescue Faraday::TimeoutError, Faraday::ConnectionFailed, Signet::RemoteServerError
    :retry
  rescue StandardError
    # Never propagate provider exceptions, request URLs, credentials or bodies to job logs.
    :failed
  end

  def regular_member?(entry, email)
    exact_user?(entry, email) && entry["role"] == "MEMBER"
  end

  def exact_user?(entry, email)
    entry["type"] == "USER" && entry["email"].to_s.casecmp?(email)
  end

  def insert(email, headers)
    response = directory_http.post(members_path, { email: email, role: "MEMBER" }.to_json,
      headers.merge("Content-Type" => "application/json"))
    return :retry if response.status == 409
    return failure(response) unless response.success?

    regular_member?(JSON.parse(response.body), email) ? :added : :review
  end

  def remove(entry, headers)
    return :protected unless entry["id"].to_s.match?(/\A[a-zA-Z0-9_-]+\z/) && entry["etag"].present?

    response = directory_http.delete("#{members_path}/#{entry['id']}", nil, headers.merge("If-Match" => entry["etag"]))
    return :retry if [ 404, 409, 412 ].include?(response.status)

    response.success? ? :removed : failure(response)
  end

  def failure(response)
    return :retry if [ 408, 429 ].include?(response.status) || response.status >= 500
    if response.status == 403
      reason = JSON.parse(response.body).dig("error", "errors", 0, "reason")
      return :retry if %w[rateLimitExceeded userRateLimitExceeded].include?(reason)
    end
    :failed
  end
end

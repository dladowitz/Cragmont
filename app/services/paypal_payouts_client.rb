require "net/http"
require "json"

class PaypalPayoutsClient
  ENDPOINTS = { "sandbox" => "api-m.sandbox.paypal.com", "live" => "api-m.paypal.com" }.freeze
  VENMO_SANDBOX_MESSAGE = "PayPal Sandbox may reject Venmo payouts. Use a Sandbox PayPal email or account ID for a supported test."
  PHONE_SANDBOX_MESSAGE = "PayPal documents phone payouts as unsupported in Sandbox. Use a Sandbox PayPal email or account ID for a supported test."
  SANDBOX_ERRORS = {
    "SANDBOX_VENMO_UNAVAILABLE" => VENMO_SANDBOX_MESSAGE,
    "SANDBOX_PHONE_UNAVAILABLE" => PHONE_SANDBOX_MESSAGE
  }.freeze
  PROVIDER_ID = /\A[A-Za-z0-9_-]{1,64}\z/
  REFRESH_BUFFER = 30
  TOKEN_LOCK = Mutex.new

  class Error < StandardError
    attr_reader :http_status, :code, :debug_id, :duplicate_batch_id

    def initialize(http_status: nil, code: nil, debug_id: nil, duplicate_batch_id: nil)
      @http_status = http_status
      @code = code
      @debug_id = debug_id
      @duplicate_batch_id = duplicate_batch_id
      super(code || "PayPal payout request could not be verified")
    end

    def retryable?
      http_status.nil? || http_status.in?([ 408, 409, 425, 429 ]) || http_status >= 500 ||
        code.in?(%w[DUPLICATE_BATCH_ID DUPLICATE_REQUEST_ID])
    end
  end

  def self.environment
    ENV.fetch("PAYPAL_ENVIRONMENT", "sandbox")
  end

  def self.configured?
    ENDPOINTS.key?(environment) && (environment != "live" || Rails.env.production?) &&
      ENV["PAYPAL_CLIENT_ID"].present? && ENV["PAYPAL_CLIENT_SECRET"].present?
  end

  def self.sending_enabled?
    configured? && (Rails.env.production? == (environment == "live")) &&
      ENV["PAYPAL_PAYOUTS_ENABLED"] == "true" && ENV["PAYPAL_WEBHOOK_ID"].present?
  end

  def self.sandbox_warning(wallet, recipient_type, environment: self.environment)
    return unless environment == "sandbox"
    return VENMO_SANDBOX_MESSAGE if wallet == "venmo"

    PHONE_SANDBOX_MESSAGE if wallet == "paypal" && recipient_type == "PHONE"
  end

  def create_payout(attempt)
    item = {
      recipient_type: attempt.recipient_type,
      recipient_wallet: PayoutDestination::WALLETS.fetch(attempt.method),
      receiver: attempt.destination_identifier,
      amount: { currency: attempt.currency, value: format("%d.%02d", *attempt.amount_cents.divmod(100)) },
      sender_item_id: attempt.sender_item_id,
      purpose: "NON_GOODS_OR_SERVICES",
      note: "Cragmont campsite reimbursement"
    }
    item[:application_context] = { social_feed_privacy: "PRIVATE" } if attempt.method == "venmo"
    request(Net::HTTP::Post, "/v1/payments/payouts", payload: {
      sender_batch_header: { sender_batch_id: attempt.sender_batch_id, email_subject: "Cragmont campsite reimbursement" },
      items: [ item ]
    }, request_id: attempt.request_id)
  end

  def payout_batch(id)
    request(Net::HTTP::Get, "/v1/payments/payouts/#{checked_id(id)}")
  end

  def payout_item(id)
    request(Net::HTTP::Get, "/v1/payments/payouts-item/#{checked_id(id)}")
  end

  def verified_webhook?(raw_event, headers)
    webhook_id = ENV["PAYPAL_WEBHOOK_ID"].presence
    return false unless webhook_id && headers.values.all?(&:present?)

    metadata = JSON.generate(headers.merge(webhook_id: webhook_id))
    verification_body = "#{metadata.delete_suffix('}')},\"webhook_event\":#{raw_event}}"
    data = request(Net::HTTP::Post, "/v1/notifications/verify-webhook-signature", body: verification_body)
    data["verification_status"] == "SUCCESS"
  end

  private

  def checked_id(id)
    return id if id.is_a?(String) && PROVIDER_ID.match?(id)

    raise Error.new(code: "INVALID_PROVIDER_ID")
  end

  def request(verb, path, payload: nil, request_id: nil, body: nil)
    raise Error.new(code: "PAYPAL_CONFIGURATION_UNAVAILABLE") unless self.class.configured?

    token = access_token
    body ||= JSON.generate(payload) if payload
    response = authorized_request(verb, path, body, request_id, token)
    if response.code.to_i == 401
      self.class.clear_token(token)
      response = authorized_request(verb, path, body, request_id, access_token)
    end
    parse_response(response)
  end

  def authorized_request(verb, path, body, request_id, token)
    req = verb.new(path)
    req["Authorization"] = "Bearer #{token}"
    req["Content-Type"] = "application/json"
    req["PayPal-Request-Id"] = request_id if request_id
    req.body = body if body
    transmit(req)
  end

  def access_token
    self.class.cached_token do
      req = Net::HTTP::Post.new("/v1/oauth2/token")
      req.basic_auth(ENV.fetch("PAYPAL_CLIENT_ID"), ENV.fetch("PAYPAL_CLIENT_SECRET"))
      req.set_form_data(grant_type: "client_credentials")
      data = parse_response(transmit(req))
      token = data["access_token"]
      expires_in = data["expires_in"]
      raise Error.new(code: "INVALID_OAUTH_RESPONSE") unless token.is_a?(String) && expires_in.is_a?(Numeric)

      [ token, expires_in ]
    end
  rescue Error => error
    # An OAuth error says nothing about the status of a previously submitted payout.
    raise Error.new(code: "PAYPAL_OAUTH_UNAVAILABLE", debug_id: error.debug_id)
  end

  def self.cached_token
    key = [ environment, ENV["PAYPAL_CLIENT_ID"] ]
    TOKEN_LOCK.synchronize do
      now = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      return @token if @token_key == key && @token_expires_at.to_f > now

      @token, expires_in = yield
      @token_key = key
      @token_expires_at = now + expires_in - REFRESH_BUFFER
      @token
    end
  end

  def self.clear_token(token)
    TOKEN_LOCK.synchronize { @token_expires_at = nil if @token == token }
  end

  def transmit(req)
    host = ENDPOINTS.fetch(self.class.environment)
    Net::HTTP.start(host, 443, use_ssl: true, open_timeout: 5, read_timeout: 10, write_timeout: 10, max_retries: 0) do |http|
      http.request(req)
    end
  rescue Timeout::Error, SocketError, SystemCallError, IOError, OpenSSL::SSL::SSLError, Net::HTTPBadResponse
    raise Error.new(code: "PAYPAL_CONNECTION_UNAVAILABLE")
  end

  def parse_response(response)
    status = response.code.to_i
    data = JSON.parse(response.body.to_s)
    raise Error.new(code: "INVALID_PAYPAL_RESPONSE") unless data.is_a?(Hash)
    return data if status.between?(200, 299)

    issues = Array(data["details"]).filter_map { |detail| detail["issue"] if detail.is_a?(Hash) }
    code = issues.find { |issue| issue.in?(%w[DUPLICATE_BATCH_ID DUPLICATE_REQUEST_ID INSUFFICIENT_FUNDS INSUFFICIENT_FUNDS_FOR_PAYOUT]) } ||
      data["name"]
    raise Error.new(http_status: status, code: sanitized_code(code),
      debug_id: data["debug_id"].to_s[PROVIDER_ID],
      duplicate_batch_id: duplicate_batch_id(data, code))
  rescue JSON::ParserError
    raise Error.new(code: "INVALID_PAYPAL_RESPONSE")
  end

  def sanitized_code(value)
    value.to_s[/\A[A-Z0-9_]{1,80}\z/] || "PAYPAL_REQUEST_REJECTED"
  end

  def duplicate_batch_id(data, code)
    return unless code.in?(%w[DUPLICATE_BATCH_ID DUPLICATE_REQUEST_ID])

    Array(data["links"]).filter_map do |link|
      next unless link.is_a?(Hash)

      # Only extract the ID. Any subsequent request uses our configured PayPal host.
      link["href"].to_s[%r{/v1/payments/payouts/([A-Za-z0-9_-]{1,64})(?:\?.*)?\z}, 1]
    end.first
  end
end

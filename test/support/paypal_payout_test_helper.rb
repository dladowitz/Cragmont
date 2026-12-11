module PaypalPayoutTestHelper
  def with_paypal_env(**overrides)
    values = {
      "PAYPAL_CLIENT_ID" => "fake-#{SecureRandom.hex(6)}",
      "PAYPAL_CLIENT_SECRET" => "test-secret",
      "PAYPAL_ENVIRONMENT" => "sandbox",
      "PAYPAL_WEBHOOK_ID" => "test-webhook",
      "PAYPAL_PAYOUTS_ENABLED" => "true"
    }.merge(overrides.transform_keys(&:to_s))
    old = ENV.to_h.slice(*values.keys)
    ENV.update(values)
    yield
  ensure
    values.keys.each { |key| ENV[key] = old[key] }
  end

  def fake_paypal(handler)
    original = PaypalPayoutsClient.instance_method(:transmit)
    PaypalPayoutsClient.define_method(:transmit) do |request|
      status, body = handler.call(request)
      Struct.new(:code, :body).new(status.to_s, body.is_a?(String) ? body : JSON.generate(body))
    end
    yield
  ensure
    PaypalPayoutsClient.define_method(:transmit, original)
    PaypalPayoutsClient.send(:private, :transmit)
  end
end

require "test_helper"
require_relative "../support/paypal_payout_test_helper"

class PaypalWebhooksControllerTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper
  include PaypalPayoutTestHelper

  test "only verified provider events enqueue reconciliation, without trusting the status in the event" do
    body = '{"event_type": "PAYMENT.PAYOUTS-ITEM.SUCCEEDED", "resource": {"payout_item_id": "ITEM-1", "payout_batch_id": "BATCH-1"}}'
    headers = {
      "Content-Type" => "application/json", "PayPal-Auth-Algo" => "SHA256withRSA",
      "PayPal-Cert-Url" => "https://api-m.paypal.com/certificate",
      "PayPal-Transmission-Id" => "example-id", "PayPal-Transmission-Sig" => "example-signature",
      "PayPal-Transmission-Time" => Time.current.iso8601
    }
    outcome = "FAILURE"
    handler = lambda do |req|
      next [ 200, { access_token: "oauth-token", expires_in: 300 } ] if req.path == "/v1/oauth2/token"

      assert_equal "/v1/notifications/verify-webhook-signature", req.path
      assert_includes req.body, body
      assert_equal "example-id", JSON.parse(req.body)["transmission_id"]
      [ 200, { verification_status: outcome } ]
    end

    with_paypal_env do
      fake_paypal(handler) do
        assert_no_enqueued_jobs do
          post paypal_webhooks_url, params: body, headers: headers.except("PayPal-Transmission-Sig")
          assert_response :bad_request
          post paypal_webhooks_url, params: body, headers: headers
          assert_response :bad_request
        end
        outcome = "SUCCESS"
        assert_enqueued_with job: PaypalPayoutSyncJob, args: [
          { item_id: "ITEM-1", batch_id: "BATCH-1", sender_item_id: nil, sender_batch_id: nil, environment: "sandbox" }
        ] do
          post paypal_webhooks_url, params: body, headers: headers
          assert_response :success
        end
      end
    end
  end
end

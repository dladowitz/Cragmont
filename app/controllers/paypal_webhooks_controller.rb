class PaypalWebhooksController < ApplicationController
  skip_forgery_protection

  EVENTS = %w[
    PAYMENT.PAYOUTSBATCH.DENIED PAYMENT.PAYOUTSBATCH.PROCESSING PAYMENT.PAYOUTSBATCH.SUCCESS
    PAYMENT.PAYOUTS-ITEM.BLOCKED PAYMENT.PAYOUTS-ITEM.CANCELED PAYMENT.PAYOUTS-ITEM.FAILED
    PAYMENT.PAYOUTS-ITEM.HELD PAYMENT.PAYOUTS-ITEM.REFUNDED PAYMENT.PAYOUTS-ITEM.RETURNED
    PAYMENT.PAYOUTS-ITEM.SUCCEEDED PAYMENT.PAYOUTS-ITEM.UNCLAIMED
  ].freeze
  SIGNATURE_HEADERS = {
    auth_algo: "PayPal-Auth-Algo", cert_url: "PayPal-Cert-Url",
    transmission_id: "PayPal-Transmission-Id", transmission_sig: "PayPal-Transmission-Sig",
    transmission_time: "PayPal-Transmission-Time"
  }.freeze

  def create
    return head :not_found unless PaypalPayoutsClient.configured? && ENV["PAYPAL_WEBHOOK_ID"].present?

    raw_body = request.raw_post
    event = JSON.parse(raw_body)
    return head :bad_request unless event.is_a?(Hash)

    headers = SIGNATURE_HEADERS.transform_values { |header| request.headers[header] }
    return head :bad_request unless PaypalPayoutsClient.new.verified_webhook?(raw_body, headers)

    enqueue_payout_sync(event) if EVENTS.include?(event["event_type"])
    head :ok
  rescue JSON::ParserError
    head :bad_request
  rescue PaypalPayoutsClient::Error
    head :service_unavailable
  end

  private

  def enqueue_payout_sync(event)
    resource = event["resource"]
    return unless resource.is_a?(Hash)

    batch_header = resource["batch_header"] || resource
    item_id = provider_id(resource["payout_item_id"])
    batch_id = provider_id(batch_header["payout_batch_id"])
    return unless item_id || batch_id

    PaypalPayoutSyncJob.perform_later(
      item_id: item_id, batch_id: batch_id,
      sender_item_id: provider_id(resource.dig("payout_item", "sender_item_id")),
      sender_batch_id: provider_id(batch_header.dig("sender_batch_header", "sender_batch_id") || resource["sender_batch_id"]),
      environment: PaypalPayoutsClient.environment
    )
  end

  def provider_id(value)
    value if value.is_a?(String) && PaypalPayoutsClient::PROVIDER_ID.match?(value)
  end
end

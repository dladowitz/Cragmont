class PaypalWebhooksController < ApplicationController
  skip_forgery_protection

  EVENTS = %w[
    PAYMENT.PAYOUTSBATCH.DENIED PAYMENT.PAYOUTSBATCH.PROCESSING PAYMENT.PAYOUTSBATCH.SUCCESS
    PAYMENT.PAYOUTS-ITEM.BLOCKED PAYMENT.PAYOUTS-ITEM.CANCELED PAYMENT.PAYOUTS-ITEM.FAILED
    PAYMENT.PAYOUTS-ITEM.HELD PAYMENT.PAYOUTS-ITEM.REFUNDED PAYMENT.PAYOUTS-ITEM.RETURNED
    PAYMENT.PAYOUTS-ITEM.SUCCEEDED PAYMENT.PAYOUTS-ITEM.UNCLAIMED
  ].freeze
  CHECKOUT_EVENTS = %w[
    CHECKOUT.ORDER.APPROVED CHECKOUT.ORDER.COMPLETED PAYMENT.CAPTURE.COMPLETED
    PAYMENT.CAPTURE.DENIED PAYMENT.CAPTURE.DECLINED PAYMENT.CAPTURE.PENDING
  ].freeze
  REFUND_EVENTS = %w[
    PAYMENT.CAPTURE.REFUNDED PAYMENT.REFUND.PENDING PAYMENT.REFUND.FAILED
    PAYMENT.REFUND.COMPLETED PAYMENT.REFUND.CANCELLED PAYMENT.REFUND.DENIED
  ].freeze
  SIGNATURE_HEADERS = {
    auth_algo: "PayPal-Auth-Algo", cert_url: "PayPal-Cert-Url",
    transmission_id: "PayPal-Transmission-Id", transmission_sig: "PayPal-Transmission-Sig",
    transmission_time: "PayPal-Transmission-Time"
  }.freeze

  def create
    return head :not_found unless PaypalClient.configured? && ENV["PAYPAL_WEBHOOK_ID"].present?

    raw_body = request.raw_post
    event = JSON.parse(raw_body)
    return head :bad_request unless event.is_a?(Hash)

    headers = SIGNATURE_HEADERS.transform_values { |header| request.headers[header] }
    return head :bad_request unless PaypalClient.new.verified_webhook?(raw_body, headers)

    enqueue_payout_sync(event) if EVENTS.include?(event["event_type"])
    enqueue_checkout_sync(event) if CHECKOUT_EVENTS.include?(event["event_type"])
    enqueue_refund_sync(event) if REFUND_EVENTS.include?(event["event_type"])
    head :ok
  rescue JSON::ParserError
    head :bad_request
  rescue PaypalClient::Error
    head :service_unavailable
  end

  private

  def enqueue_refund_sync(event)
    return unless event["resource"].is_a?(Hash)
    refund_id = provider_id(event.dig("resource", "id"))
    return unless refund_id

    refund = CampsiteSignupPaymentRefund.paypal_source.pending.find_by(paypal_refund_id: refund_id)
    PaypalRefundJob.perform_later(refund.id) if refund
  end

  def enqueue_checkout_sync(event)
    resource = event["resource"]
    return unless resource.is_a?(Hash)

    order_id = if event["event_type"].start_with?("CHECKOUT.")
      resource["id"]
    else
      resource.dig("supplementary_data", "related_ids", "order_id")
    end
    payments = CampsiteSignupPayment.paypal_source.pending.where(paypal_environment: PaypalClient.environment)
    payment = if provider_id(order_id)
      payments.find_by(paypal_order_id: order_id)
    elsif event["event_type"].start_with?("PAYMENT.CAPTURE.") && provider_id(resource["id"])
      payments.find_by(paypal_capture_id: resource["id"])
    end
    PaypalCheckoutSyncJob.perform_later(payment.id) if payment
  end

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
    value if value.is_a?(String) && PaypalClient::PROVIDER_ID.match?(value)
  end
end

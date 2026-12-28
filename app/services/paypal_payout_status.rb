class PaypalPayoutStatus
  STATUSES = {
    "NEW" => "processing", "PENDING" => "processing", "PROCESSING" => "processing",
    "UNCLAIMED" => "unclaimed", "ONHOLD" => "held", "ON_HOLD" => "held", "HELD" => "held",
    "BLOCKED" => "blocked", "SUCCESS" => "succeeded", "SUCCEEDED" => "succeeded",
    "FAILED" => "failed", "DENIED" => "failed", "RETURNED" => "returned", "REFUNDED" => "returned", "REVERSED" => "returned",
    "CANCELED" => "canceled", "CANCELLED" => "canceled"
  }.freeze

  def initialize(attempt)
    @attempt = attempt
  end

  # Caller locks the attempt across the provider read and the update.
  def record_item!(item)
    details = item.fetch("payout_item", {})
    unless matches?(item, details)
      @attempt.update!(failure_code: "SUBMISSION_MISMATCH")
      return
    end

    exact_status = item["transaction_status"]
    status = STATUSES[exact_status]
    update!(status, provider_status: exact_status, provider_item_id: item["payout_item_id"],
      provider_batch_id: item["payout_batch_id"], provider_transaction_id: item["transaction_id"],
      provider_fee_cents: usd_cents(item["payout_item_fee"]),
      failure_code: item.dig("errors", "name").to_s[/\A[A-Z0-9_]{1,80}\z/],
      provider_debug_id: item.dig("errors", "debug_id").to_s[PaypalPayoutsClient::PROVIDER_ID],
      completed_at: exact_time(item["time_processed"]))
  end

  def record_batch!(batch)
    header = batch.fetch("batch_header", {})
    if header.dig("sender_batch_header", "sender_batch_id") != @attempt.sender_batch_id
      @attempt.update!(failure_code: "SUBMISSION_MISMATCH")
      return
    end

    item = Array(batch["items"]).find { |entry| entry.dig("payout_item", "sender_item_id") == @attempt.sender_item_id }
    return record_item!(item.merge("payout_batch_id" => header["payout_batch_id"])) if item

    status = { "DENIED" => "failed", "CANCELED" => "canceled" }[header["batch_status"]]
    update!(status, provider_batch_id: header["payout_batch_id"], provider_status: header["batch_status"])
  end

  def reject!(error)
    update!("failed", failure_code: error.code, provider_debug_id: error.debug_id)
  end

  private

  def matches?(item, details)
    details["sender_item_id"] == @attempt.sender_item_id &&
      item["payout_item_id"].to_s.match?(PaypalPayoutsClient::PROVIDER_ID) &&
      (@attempt.provider_item_id.nil? || @attempt.provider_item_id == item["payout_item_id"]) &&
      item["payout_batch_id"].to_s.match?(PaypalPayoutsClient::PROVIDER_ID) &&
      (@attempt.provider_batch_id.nil? || @attempt.provider_batch_id == item["payout_batch_id"]) &&
      usd_cents(details["amount"]) == @attempt.amount_cents &&
      receiver_matches?(details) &&
      details.fetch("recipient_wallet", "PAYPAL").to_s.casecmp?(@attempt.method)
  end

  def receiver_matches?(details)
    type = @attempt.recipient_type
    if (@attempt.venmo_recipient_type || @attempt.paypal_recipient_type) && details["recipient_type"].present?
      return false if details["recipient_type"] != type
    end

    receiver = details["receiver"].to_s
    destination = @attempt.destination_identifier
    return false if destination.blank?

    case type
    when "PHONE"
      PayoutDestination.normalize_phone(receiver, wallet: @attempt.method) == destination || receiver == destination.delete_prefix("+")
    when "USER_HANDLE" then PayoutDestination.bare_handle(receiver).casecmp?(PayoutDestination.bare_handle(destination))
    else receiver.casecmp?(destination)
    end
  end

  def update!(status, **attributes)
    prior_status = @attempt.status
    if !@attempt.active? && !(prior_status == "succeeded" && status == "returned")
      return
    end

    new_status = status || prior_status
    completed_at = new_status == "succeeded" ? (attributes.delete(:completed_at) || Time.current) : @attempt.completed_at
    @attempt.update!(attributes.except(:completed_at).compact.merge(status: new_status, completed_at: completed_at,
      failure_code: attributes[:failure_code]))
    return unless new_status != prior_status && new_status.in?(CampsiteReimbursementAttempt::NOTIFIABLE_STATUSES)

    # Configuration or balance issues are actions for Finance, not the recipient.
    return if new_status == "failed" && !@attempt.provider_item_id

    notice = @attempt.notices.find_or_create_by!(status: new_status)
    CampsiteReimbursementNoticeJob.perform_later(notice.id)
  end

  def usd_cents(amount)
    return unless amount.is_a?(Hash) && amount["currency"] == "USD" && amount["value"].to_s.match?(/\A\d{1,9}(?:\.\d{1,2})?\z/)

    (BigDecimal(amount["value"]) * 100).to_i
  end

  def exact_time(value)
    Time.iso8601(value) if value.present?
  rescue ArgumentError
    nil
  end
end

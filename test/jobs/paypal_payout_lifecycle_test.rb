require "test_helper"
require_relative "../support/paypal_payout_test_helper"

class PaypalPayoutLifecycleTest < ActiveJob::TestCase
  include ActionMailer::TestHelper
  include PaypalPayoutTestHelper

  setup do
    @site = campsites(:yosemite_a)
    @recipient = users(:alex)
    @finance = assign_role(users(:sam), :finance_admin)
    @site.update!(registration_fee: "84.25")
    @recipient.create_payout_destination!(wallet: "venmo", identifier: "faux-climber", confirmed_at: Time.current)
    @batch_id = "PAYPALBATCH1"
    @item_id = "PAYPALITEM1"
  end

  test "first submission requires a fully confirmed linked request" do
    with_live_venmo_env do
      request = @recipient.reimbursement_requests.create!(campground: campgrounds(:hidden_valley), campsite: @site,
        arrival_date: @site.arrival_date, checkout_date: @site.checkout_date, fees_paid: "84.25",
        field_confirmations: ReimbursementRequest::REVIEW_FIELDS.index_with { @finance.id })
      attempt = queue_payment
      request.update!(field_confirmations: {})
      fake_paypal(->(_) { flunk "Unexpected PayPal call" }) { PaypalPayoutJob.perform_now(attempt.id) }
      assert_equal "canceled", attempt.reload.status
      assert_equal "REQUEST_UNCONFIRMED", attempt.failure_code
    end
  end

  test "standalone payouts settle and reopen only the matching request" do
    with_live_venmo_env do
      attributes = { campground: campgrounds(:hidden_valley), arrival_date: @site.arrival_date,
        checkout_date: @site.checkout_date, fees_paid: "84.25",
        field_confirmations: ReimbursementRequest::REVIEW_FIELDS.index_with { @finance.id } }
      submission = @recipient.reimbursement_requests.create!(attributes)
      other = @recipient.reimbursement_requests.create!(attributes.merge(campsite_number: "02"))
      payment = CampsiteReimbursementPayment.new(submission, @finance)
      token = payment.review.last
      assert_raises(CampsiteReimbursementPayment::Unavailable) do
        CampsiteReimbursementPayment.new(other, @finance).queue!(token)
      end
      attempt = payment.queue!(token)
      handler = lambda do |req|
        case req.path
        when "/v1/oauth2/token" then oauth_response
        when "/v1/payments/payouts" then [ 201, { batch_header: batch(attempt).fetch("batch_header") } ]
        when "/v1/payments/payouts/#{@batch_id}" then [ 200, batch(attempt, item_status: "SUCCESS") ]
        when "/v1/payments/payouts-item/#{@item_id}" then [ 200, item(attempt, "REFUNDED") ]
        else flunk("Unexpected PayPal endpoint #{req.path}")
        end
      end
      fake_paypal(handler) do
        PaypalPayoutJob.perform_now(attempt.id)
        assert submission.reload.pending?
        PaypalPayoutSyncJob.perform_now(attempt_id: attempt.id)
        assert submission.reload.paid?
        assert other.reload.pending?
        PaypalPayoutSyncJob.perform_now(item_id: @item_id)
        assert submission.reload.pending?
        assert submission.reviewable?
      end
    end
  end

  test "club expense notifications use the saved expense while provider messages omit private details" do
    with_paypal_env do
      expense = @recipient.reimbursement_requests.create!(request_type: "club_expense", expense_date: "2026-06-30",
        description: "Club event supplies", paid_to: "Private Vendor", fees_paid: "84.25")
      assert_empty expense.field_confirmations
      service = CampsiteReimbursementPayment.new(expense, @finance)
      attempt = service.queue!(service.review.last)
      handler = lambda do |req|
        case req.path
        when "/v1/oauth2/token" then oauth_response
        when "/v1/payments/payouts"
          payload = JSON.parse(req.body)
          assert_equal "Cragmont club expense reimbursement", payload.dig("sender_batch_header", "email_subject")
          assert_equal "Cragmont club expense reimbursement", payload.fetch("items").sole["note"]
          refute_includes req.body, expense.description
          refute_includes req.body, expense.paid_to
          [ 201, { batch_header: batch(attempt).fetch("batch_header") } ]
        when "/v1/payments/payouts/#{@batch_id}" then [ 200, batch(attempt, item_status: "SUCCESS") ]
        when "/v1/payments/payouts-item/#{@item_id}" then [ 200, item(attempt, "RETURNED") ]
        else flunk("Unexpected PayPal endpoint #{req.path}")
        end
      end
      fake_paypal(handler) do
        PaypalPayoutJob.perform_now(attempt.id)
        PaypalPayoutSyncJob.perform_now(attempt_id: attempt.id)
        assert expense.reload.paid?
        expense.update!(description: "Updated club event")
        message = PayoutMailer.reimbursement_status(attempt.notices.find_by!(status: "succeeded"))
        assert_equal [ @recipient.email ], message.to
        [ message.text_part, message.html_part ].each do |part|
          assert_includes part.body.decoded, "Club event supplies on June 30, 2026"
          refute_match(/campsite/i, part.body.decoded)
        end
        PaypalPayoutSyncJob.perform_now(item_id: @item_id)
        assert expense.reload.pending?
        assert expense.reviewable?
        assert_not expense.available_for_trip?
      end
    end
  end

  test "standalone request confirmations are rechecked before submission" do
    with_live_venmo_env do
      submission = @recipient.reimbursement_requests.create!(campground: campgrounds(:hidden_valley),
        arrival_date: @site.arrival_date, checkout_date: @site.checkout_date, fees_paid: "84.25",
        field_confirmations: ReimbursementRequest::REVIEW_FIELDS.index_with { @finance.id })
      payment = CampsiteReimbursementPayment.new(submission, @finance)
      attempt = payment.queue!(payment.review.last)
      submission.update!(field_confirmations: {})
      fake_paypal(->(_) { flunk "Unexpected PayPal call" }) { PaypalPayoutJob.perform_now(attempt.id) }
      assert_equal "canceled", attempt.reload.status
      assert_equal "REQUEST_UNCONFIRMED", attempt.failure_code
    end
  end

  test "a timeout or server retry reuses every key and recovers the original batch" do
    with_live_venmo_env do
      attempt = queue_payment
      # A queued attempt from before handles were normalized at capture.
      attempt.update_column(:destination_identifier, "@faux-climber")
      submissions = []
      handler = lambda do |req|
        case req.path
        when "/v1/oauth2/token" then oauth_response
        when "/v1/payments/payouts"
          submissions << [ req["PayPal-Request-Id"], JSON.parse(req.body) ]
          case submissions.size
          when 1 then raise PaypalPayoutsClient::Error.new(code: "PAYPAL_CONNECTION_UNAVAILABLE")
          when 2 then [ 429, { name: "RATE_LIMIT_REACHED" } ]
          when 3 then [ 503, { name: "SERVICE_UNAVAILABLE" } ]
          else
            [ 400, { name: "VALIDATION_ERROR", details: [ { issue: "DUPLICATE_BATCH_ID" } ],
              links: [ { href: "https://api-m.paypal.com/v1/payments/payouts/#{@batch_id}" } ] } ]
          end
        when "/v1/payments/payouts/#{@batch_id}"
          [ 200, batch(attempt, item_status: "SUCCESS") ]
        else flunk("Unexpected PayPal endpoint #{req.path}")
        end
      end

      fake_paypal(handler) do
        3.times do
          PaypalPayoutJob.perform_now(attempt.id)
          assert_equal "processing", attempt.reload.status
          assert_equal "SUBMISSION_UNCONFIRMED", attempt.failure_code
          assert_nil attempt.provider_batch_id
          travel 3.minutes
        end
        PaypalPayoutJob.perform_now(attempt.id)
        assert_equal @batch_id, attempt.reload.provider_batch_id
        refute @site.reload.registration_reimbursed?
        PaypalPayoutSyncJob.perform_now(attempt_id: attempt.id)
      end

      assert_equal "@faux-climber", attempt.reload.destination_identifier
      assert_equal 4, submissions.size
      assert_equal 1, submissions.uniq.size
      request_id, body = submissions.first
      assert_equal attempt.request_id, request_id
      assert_equal attempt.sender_batch_id, body.dig("sender_batch_header", "sender_batch_id")
      assert_equal({
        "recipient_type" => "USER_HANDLE", "recipient_wallet" => "Venmo", "receiver" => "faux-climber",
        "amount" => { "currency" => "USD", "value" => "84.25" }, "sender_item_id" => attempt.sender_item_id,
        "purpose" => "NON_GOODS_OR_SERVICES", "note" => "Cragmont campsite reimbursement",
        "application_context" => { "social_feed_privacy" => "PRIVATE" }
      }, body.fetch("items").sole)
      assert @site.reload.registration_reimbursed?
      assert_equal 25, attempt.reload.provider_fee_cents
    end
  ensure
    travel_back
  end

  test "the API client refuses PayPal.Me handles before any provider request" do
    attempt = CampsiteReimbursementAttempt.new(method: "paypal", paypal_recipient_type: "PAYPAL_ME", destination_identifier: "@Climber42")
    fake_paypal(->(_) { flunk "PayPal.Me is manual only" }) do
      error = assert_raises(PaypalPayoutsClient::Error) { PaypalPayoutsClient.new.create_payout(attempt) }
      assert_equal "MANUAL_PAYMENT_ONLY", error.code
    end
  end

  test "a new Venmo payout removes the prefix from a legacy phone-shaped handle" do
    with_live_venmo_env do
      @recipient.payout_destination.update_column(:identifier, "@4155550123")
      attempt = queue_payment
      assert_equal "4155550123", attempt.destination_identifier
      assert_equal "@4155550123", @recipient.payout_destination.reload.identifier
      handler = lambda do |req|
        case req.path
        when "/v1/oauth2/token" then oauth_response
        when "/v1/payments/payouts"
          data = JSON.parse(req.body).fetch("items").sole
          assert_equal [ "USER_HANDLE", "Venmo", "4155550123" ], data.values_at("recipient_type", "recipient_wallet", "receiver")
          [ 201, { batch_header: { payout_batch_id: @batch_id, batch_status: "PENDING" } } ]
        when "/v1/payments/payouts/#{@batch_id}"
          result = batch(attempt, item_status: "SUCCESS")
          result.fetch("items").sole.fetch("payout_item")["receiver"] = "@4155550123"
          [ 200, result ]
        else flunk("Unexpected PayPal endpoint #{req.path}")
        end
      end

      fake_paypal(handler) do
        PaypalPayoutJob.perform_now(attempt.id)
        PaypalPayoutSyncJob.perform_now(attempt_id: attempt.id)
      end

      assert_equal "succeeded", attempt.reload.status
    end
  end

  [
    [ "venmo", "EMAIL", "venmo-wallet@example.com", "venmo-wallet@example.com", "VENMO-WALLET@example.com", "v•••@•••" ],
    [ "venmo", "PHONE", "(415) 555-0123", "+14155550123", "14155550123", "•••-•••-0123" ],
    [ "paypal", "PHONE", "+44 7700 900123", "+447700900123", "447700900123", "•••-•••-0123" ]
  ].each do |wallet, recipient_type, identifier, receiver, echoed_receiver, masked_receiver|
    test "#{wallet} sends and reconciles #{recipient_type} using the queued destination" do
      with_live_venmo_env do
        destination = @recipient.payout_destination
        destination.update!(wallet: wallet, "#{wallet}_recipient_type" => recipient_type, identifier: identifier)
        attempt = queue_payment
        destination.update!(wallet: "venmo", venmo_recipient_type: "USER_HANDLE", identifier: "updated-handle")
        assert_equal masked_receiver, attempt.masked_destination

        handler = lambda do |req|
          case req.path
          when "/v1/oauth2/token" then oauth_response
          when "/v1/payments/payouts"
            data = JSON.parse(req.body).fetch("items").sole
            assert_equal [ recipient_type, PayoutDestination::WALLETS.fetch(wallet), receiver ], data.values_at("recipient_type", "recipient_wallet", "receiver")
            assert_equal wallet == "venmo", data.key?("application_context")
            [ 201, { batch_header: { payout_batch_id: @batch_id, batch_status: "PENDING" } } ]
          when "/v1/payments/payouts/#{@batch_id}"
            result = batch(attempt, item_status: "SUCCESS")
            details = result.fetch("items").sole.fetch("payout_item")
            details.merge!("receiver" => echoed_receiver, "recipient_type" => recipient_type)
            [ 200, result ]
          else flunk("Unexpected PayPal endpoint #{req.path}")
          end
        end

        fake_paypal(handler) do
          PaypalPayoutJob.perform_now(attempt.id)
          PaypalPayoutSyncJob.perform_now(attempt_id: attempt.id)
        end

        assert_equal "succeeded", attempt.reload.status
      end
    end
  end

  test "PayPal email payload refreshes expired OAuth and insufficient funds enables manual recording" do
    with_paypal_env do
      @recipient.payout_destination.update!(wallet: "paypal", identifier: "payout-wallet@example.com")
      attempt = queue_payment
      token_calls = 0
      post_calls = 0
      handler = lambda do |req|
        if req.path == "/v1/oauth2/token"
          token_calls += 1
          oauth_response("token-#{token_calls}")
        else
          post_calls += 1
          assert_equal "Bearer token-#{post_calls}", req["Authorization"]
          data = JSON.parse(req.body).fetch("items").sole
          assert_equal [ "EMAIL", "PayPal", "payout-wallet@example.com" ], data.values_at("recipient_type", "recipient_wallet", "receiver")
          refute data.key?("application_context")
          if post_calls == 1
            [ 401, { name: "AUTHENTICATION_FAILURE" } ]
          else
            [ 400, { name: "INSUFFICIENT_FUNDS", debug_id: "DEBUG123" } ]
          end
        end
      end

      fake_paypal(handler) { PaypalPayoutJob.perform_now(attempt.id) }
      assert_equal 2, token_calls
      assert_equal "failed", attempt.reload.status
      assert_equal "INSUFFICIENT_FUNDS", attempt.failure_code
      assert_equal "DEBUG123", attempt.provider_debug_id
      assert_empty attempt.notices
      payment.record_manual!(version: @site.reload.manual_reimbursement_version, sender_id: @finance.id, method: "other", date: Date.current.iso8601, notes: nil, reference: "123")
      assert @site.reload.registration_reimbursed?
      assert_equal %w[succeeded failed], @site.campsite_reimbursement.attempts.pluck(:status)
    end
  end

  test "held and unclaimed payouts are incomplete and provider returns reopen a completed reimbursement" do
    with_live_venmo_env do
      request = @recipient.reimbursement_requests.create!(campground: campgrounds(:hidden_valley), campsite: @site,
        arrival_date: @site.arrival_date, checkout_date: @site.checkout_date, fees_paid: "84.25",
        field_confirmations: ReimbursementRequest::REVIEW_FIELDS.index_with { @finance.id })
      attempt = queue_payment
      status = "ONHOLD"
      handler = lambda do |req|
        case req.path
        when "/v1/oauth2/token" then oauth_response
        when "/v1/payments/payouts" then [ 201, { batch_header: batch(attempt).fetch("batch_header") } ]
        when "/v1/payments/payouts/#{@batch_id}" then [ 200, batch(attempt, item_status: status) ]
        when "/v1/payments/payouts-item/#{@item_id}" then [ 200, item(attempt, status) ]
        else flunk("Unexpected PayPal endpoint #{req.path}")
        end
      end

      fake_paypal(handler) do
        PaypalPayoutJob.perform_now(attempt.id)
        assert_equal "processing", attempt.reload.status
        PaypalPayoutReconciliationJob.perform_later
        ENV["PAYPAL_PAYOUTS_ENABLED"] = "false"
        assert_no_enqueued_jobs { perform_enqueued_jobs(only: PaypalPayoutReconciliationJob) }
        ENV["PAYPAL_PAYOUTS_ENABLED"] = "true"
        assert_enqueued_with(job: PaypalPayoutSyncJob, args: [ { attempt_id: attempt.id } ]) { PaypalPayoutReconciliationJob.perform_now }
        PaypalPayoutSyncJob.perform_now(attempt_id: attempt.id)
        assert_equal "held", attempt.reload.status
        refute @site.reload.registration_reimbursed?

        status = "UNCLAIMED"
        2.times { PaypalPayoutSyncJob.perform_now(item_id: @item_id) }
        assert_equal 1, attempt.notices.where(status: "unclaimed").count
        assert_emails(1) { 2.times { CampsiteReimbursementNoticeJob.perform_now(attempt.notices.find_by!(status: "unclaimed").id) } }
        notification = ActionMailer::Base.deliveries.last
        assert_includes notification.text_part.body.decoded, "Check your Venmo account"
        html = Nokogiri::HTML(notification.html_part.body.decoded)
        assert_includes html.at_css(".email-header").text, "Cragmont"
        assert_includes html.at_css(".email-body").text, "Check your Venmo account"
        assert_includes html.at_css(".email-body").text, "$84.25"
        assert_includes html.at_css(".email-body > :last-child")["class"], "email-liability-note"
        refute @site.reload.registration_reimbursed?

        assert request.reload.pending?
        status = "SUCCESS"
        2.times { PaypalPayoutSyncJob.perform_now(item_id: @item_id) }
        assert_equal 1, attempt.notices.where(status: "succeeded").count
        assert_emails(1) { CampsiteReimbursementNoticeJob.perform_now(attempt.notices.find_by!(status: "succeeded").id) }
        assert_includes ActionMailer::Base.deliveries.last.html_part.body.decoded, "Your reimbursement was paid"
        assert @site.reload.registration_reimbursed?
        assert request.reload.paid?
        status = "PENDING"
        PaypalPayoutSyncJob.perform_now(item_id: @item_id)
        assert @site.reload.registration_reimbursed?

        assert request.reload.paid?
        status = "REFUNDED"
        PaypalPayoutSyncJob.perform_now(item_id: @item_id)
        assert_equal "returned", attempt.reload.status
        assert_emails(1) { CampsiteReimbursementNoticeJob.perform_now(attempt.notices.find_by!(status: "returned").id) }
        html = Nokogiri::HTML(ActionMailer::Base.deliveries.last.html_part.body.decoded)
        assert_includes ActionMailer::Base.deliveries.last.text_part.body.decoded, "http://example.com/reimbursements"
        assert_equal "reimbursement account", html.at_css(".email-body a[href='http://example.com/reimbursements']").text
        refute @site.reload.registration_reimbursed?
        assert request.reload.pending?
        assert_equal "queued", queue_payment.status
      end
    end
  end

  test "ambiguous requests past the retry cutoff block another payment" do
    with_live_venmo_env do
      attempt = queue_payment
      attempt.update!(status: "processing", submitted_at: 2.days.ago, last_submitted_at: 2.days.ago)
      fake_paypal(->(_request) { flunk("Expired payout retries must never be resent") }) do
        PaypalPayoutJob.perform_now(attempt.id)
      end
      assert_equal "SUBMISSION_UNCONFIRMED", attempt.reload.failure_code
      assert_raises(CampsiteReimbursementPayment::Unavailable) { payment.review }
    end
  end

  test "a queued payment cannot start for a soft-deleted recipient" do
    with_live_venmo_env do
      attempt = queue_payment
      @recipient.soft_delete!
      fake_paypal(->(_request) { flunk("Do not initiate a payout for a deleted account") }) do
        PaypalPayoutJob.perform_now(attempt.id)
      end
      assert_equal "canceled", attempt.reload.status
      assert_equal @recipient.id, attempt.recipient_id
    end
  end

  test "database prevents a second active attempt and account deletion preserves the payout audit" do
    with_live_venmo_env do
      attempt = queue_payment
      assert_raises ActiveRecord::RecordNotUnique do
        CampsiteReimbursementAttempt.transaction(requires_new: true) do
          attempt.dup.tap do |duplicate|
            duplicate.assign_attributes(sender_batch_id: "another-batch", sender_item_id: "another-item", request_id: "another-key")
            duplicate.save!
          end
        end
      end

      @recipient.soft_delete!
      @recipient.permanently_delete!
      assert_nil attempt.reload.recipient_id
      assert_equal "Alex Rivera", attempt.recipient_name
      assert_equal "faux-climber", attempt.destination_identifier
      assert_nil PayoutDestination.find_by(user_id: @recipient.id)
      fake_paypal(->(_request) { flunk("Never initiate a queued payout for a removed recipient") }) do
        PaypalPayoutJob.perform_now(attempt.id)
      end
      assert_equal "canceled", attempt.reload.status
    end
  end

  {
    "Venmo" => [ { wallet: "venmo", identifier: "faux-climber" }, "USER_HANDLE", "faux-climber" ],
    "PayPal" => [ { wallet: "paypal", paypal_recipient_type: "PHONE", identifier: "415-555-0123" }, "PHONE", "+14155550123" ]
  }.each do |wallet_name, (attributes, recipient_type, receiver)|
    test "sandbox submits a #{wallet_name} test payout and records the provider rejection" do
      @recipient.payout_destination.update!(attributes)

      with_paypal_env do
        attempt = queue_payment
        handler = lambda do |request|
          case request.path
          when "/v1/oauth2/token" then oauth_response
          when "/v1/payments/payouts"
            item = JSON.parse(request.body).fetch("items").sole
            assert_equal [ recipient_type, wallet_name, receiver ], item.values_at("recipient_type", "recipient_wallet", "receiver")
            [ 400, { name: "VALIDATION_ERROR", debug_id: "SANDBOXDEBUG" } ]
          else flunk("Unexpected PayPal endpoint #{request.path}")
          end
        end
        fake_paypal(handler) { PaypalPayoutJob.perform_now(attempt.id) }

        assert_equal [ "failed", "VALIDATION_ERROR", "SANDBOXDEBUG" ],
          [ attempt.reload.status, attempt.failure_code, attempt.provider_debug_id ]
        assert attempt.submitted_at
        refute @site.reload.registration_reimbursed?
      end
    end
  end

  test "live credentials mode is rejected outside production" do
    with_paypal_env(PAYPAL_ENVIRONMENT: "live") do
      refute PaypalPayoutsClient.configured?
      refute PaypalPayoutsClient.sending_enabled?
      assert_raises(CampsiteReimbursementPayment::Unavailable) { payment.review }
    end
  end

  private

  def with_live_venmo_env
    environment = Rails.env
    environment.define_singleton_method(:production?) { true }
    with_paypal_env(PAYPAL_ENVIRONMENT: "live") { yield }
  ensure
    environment.singleton_class.remove_method(:production?)
  end

  def payment
    CampsiteReimbursementPayment.new(@site.reload, @finance)
  end

  def queue_payment
    service = payment
    _, token = service.review
    service.queue!(token)
  end

  def oauth_response(token = "oauth-token")
    [ 200, { access_token: token, expires_in: 300 } ]
  end

  def batch(attempt, item_status: "PENDING")
    { "batch_header" => { "payout_batch_id" => @batch_id, "batch_status" => "SUCCESS",
      "sender_batch_header" => { "sender_batch_id" => attempt.sender_batch_id } },
      "items" => [ item(attempt, item_status) ] }
  end

  def item(attempt, status)
    { "payout_item_id" => @item_id, "payout_batch_id" => @batch_id, "transaction_id" => "TX1",
      "transaction_status" => status, "payout_item_fee" => { "currency" => "USD", "value" => "0.25" },
      "payout_item" => { "receiver" => attempt.destination_identifier, "recipient_wallet" => attempt.method.upcase,
        "sender_item_id" => attempt.sender_item_id, "amount" => { "currency" => "USD", "value" => "84.25" } } }
  end
end

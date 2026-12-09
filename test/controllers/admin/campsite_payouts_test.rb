require "test_helper"
require_relative "../../support/paypal_payout_test_helper"

class Admin::CampsitePayoutsTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper
  include PaypalPayoutTestHelper

  setup do
    @trip = trips(:yosemite)
    @site = campsites(:yosemite_a)
    @recipient = users(:alex)
    @finance = assign_role(users(:sam), :finance_admin)
    @site.update!(registered_by: @recipient, registration_fee: "84.25")
    @destination = @recipient.create_payout_destination!(wallet: "paypal", identifier: "wallet-private@example.com", confirmed_at: Time.current)
    log_in_as(@finance)
  end

  test "finance reviews and queues the exact payout for a non-member registrant" do
    @recipient.update!(member: false)

    with_paypal_env do
      get admin_campsite_reimbursements_url
      assert_select "a", text: "Review payout"
      refute_includes response.body, @destination.identifier
      get review_path
      assert_response :success
      assert_includes response.body, @destination.identifier
      assert_includes response.body, "$84.25"
      token = css_select("input[name='payout_review_token']").first["value"]

      assert_enqueued_with(job: PaypalPayoutJob) { post send_path, params: { payout_review_token: token, amount_cents: 1 } }
      assert_response :see_other
      attempt = @site.reload.reimbursement_attempt
      assert_equal [ "queued", 8425, @recipient.id, @finance.id, @destination.identifier ],
        [ attempt.status, attempt.amount_cents, attempt.recipient_id, attempt.initiated_by_id, attempt.destination_identifier ]
      refute @site.registration_reimbursed?

      @destination.update!(identifier: "replacement@example.com")
      assert_equal "wallet-private@example.com", attempt.reload.destination_identifier
      get admin_trip_url(@trip)
      assert_response :success
      assert_select "#admin-campsite-#{@site.id} .campsite-fee-summary" do
        assert_select ".payout-destination-value", text: /Reimbursement account:\s*PayPal · replacement@example.com/
        assert_select ".campsite-reimbursement-details", text: /Queued · PayPal · w•••@•••/
      end
      refute_includes response.body, attempt.destination_identifier
      assert_no_difference "CampsiteReimbursementAttempt.count" do
        post send_path, params: { payout_review_token: token }
        patch manual_path, params: manual_params
      end
      get registration_reimbursement_history_admin_trip_campsite_url(@trip, @site)
      assert_response :success
      assert_includes response.body, "Queued"
      assert_select "dd.payout-destination-value", text: "PayPal · wallet-private@example.com"
      refute_includes response.body, @destination.identifier
    end
  end

  test "sandbox explains why Venmo is unavailable and blocks the send" do
    @destination.update!(wallet: "venmo", identifier: "@cragmont-test")

    with_paypal_env do
      get admin_campsite_reimbursements_url
      assert_select "a", text: "Review payout", count: 0
      assert_includes response.body, PaypalPayoutsClient::VENMO_SANDBOX_MESSAGE

      assert_no_enqueued_jobs do
        post send_path, params: { payout_review_token: "unused" }
      end
      assert_equal PaypalPayoutsClient::VENMO_SANDBOX_MESSAGE, flash[:alert]
      assert_nil @site.reload.reimbursement_attempt
    end
  end

  test "changes after review require a new confirmation" do
    with_paypal_env do
      get review_path
      token = css_select("input[name='payout_review_token']").first["value"]
      @destination.update!(identifier: "replacement@example.com")
      assert_no_difference "CampsiteReimbursementAttempt.count" do
        post send_path, params: { payout_review_token: token }
      end
      assert_match "details changed", flash[:alert]
    end
  end

  test "coordinators cannot open the destination or submit either payment action" do
    coordinator = User.create!(first_name: "Assigned", last_name: "Coordinator", email: "coordinator@example.com", password: "password")
    @trip.update!(campsite_coordinator: coordinator)
    delete session_url
    log_in_as(coordinator)

    with_paypal_env do
      get admin_trip_url(@trip)
      assert_response :success
      assert_select "#admin-campsite-#{@site.id} .campsite-fee-summary .payout-destination-value", count: 0
      refute_includes response.body, @destination.identifier
      get review_path
      assert_response :redirect
      refute_includes response.body, @destination.identifier
      get registration_reimbursement_history_admin_trip_campsite_url(@trip, @site)
      assert_response :redirect
      assert_no_difference "CampsiteReimbursementAttempt.count" do
        post send_path, params: { payout_review_token: "fabricated" }
        patch manual_path, params: manual_params
      end
    end
  end

  test "manual recording is available with the API disabled and saves a confirmation number" do
    with_paypal_env(PAYPAL_PAYOUTS_ENABLED: "false") do
      get review_path
      assert_response :redirect
      assert_no_enqueued_jobs { patch manual_path, params: manual_params }
      assert @site.reload.registration_reimbursed?
      attempt = @site.reimbursement_attempt
      assert_equal [ "check", "CHECK-123", "Club account", @finance.id, @recipient.id ],
        [ attempt.method, attempt.manual_reference, attempt.manual_notes, attempt.manual_sender_id, attempt.recipient_id ]
    end
  end

  test "finance can cancel an unsubmitted payout and then record an external payment" do
    with_paypal_env do
      get review_path
      token = css_select("input[name='payout_review_token']").first["value"]
      post send_path, params: { payout_review_token: token }
      attempt = @site.reload.reimbursement_attempt
      get admin_campsite_reimbursements_url
      assert_select "button", text: "Cancel queued payout"

      post cancel_registration_payout_admin_trip_campsite_url(@trip, @site)
      assert_equal "canceled", attempt.reload.status
      patch manual_path, params: manual_params
      assert @site.reload.registration_reimbursed?
    end
  end

  private

  def review_path
    review_registration_payout_admin_trip_campsite_url(@trip, @site)
  end

  def send_path
    send_registration_payout_admin_trip_campsite_url(@trip, @site)
  end

  def manual_path
    record_registration_reimbursement_admin_trip_campsite_url(@trip, @site)
  end

  def manual_params
    { campsite: { registration_reimbursed_by_id: @finance.id, registration_reimbursed_at: Date.current.iso8601,
      registration_reimbursement_method: "check", registration_reimbursement_notes: "Club account", manual_reference: "CHECK-123" } }
  end
end

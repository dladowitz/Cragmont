require "test_helper"
require_relative "../../support/paypal_payout_test_helper"

class Admin::PaypalMeTest < ActionDispatch::IntegrationTest
  include PaypalPayoutTestHelper
  include ActionMailer::TestHelper
  include ActiveJob::TestHelper

  setup do
    @member = users(:sam)
    @finance = assign_role(users(:alex), :finance_admin)
    @expense = @member.reimbursement_requests.create!(request_type: "club_expense", expense_date: "2026-07-01",
      description: "Private description", fees_paid: "14.05")
  end

  test "members can edit PayPal contacts and invalid edits leave saved accounts intact" do
    destination = @member.create_payout_destination!(wallet: "paypal", identifier: "sample@example.test", confirmed_at: 1.day.ago)
    [ [ @member, profile_payout_destination_path, edit_profile_payout_destination_path ],
      [ @finance, admin_user_payout_destination_path(@member), edit_admin_user_payout_destination_path(@member) ] ].each do |actor, path, edit|
      log_in_as(actor)
      [ [ "EMAIL", "legacy@example.test" ], [ "PHONE", "+14155550123" ] ].each do |type, identifier|
        destination.update!(paypal_recipient_type: type, identifier: identifier)
        before = destination.reload.notification_settings
        get edit
        if actor == @member
          assert_select "#payout_destination_paypal_recipient_type option[selected][value=?]", type
          assert_select "#payout_destination_identifier[value=?]", identifier
        else
          assert_select ".payout-paypal-hint", text: /saved PayPal account is unchanged/
          assert_select "select#payout_destination_paypal_recipient_type", count: 0
          assert_select "#payout_destination_identifier[value]:not([value=''])", count: 0
        end
        assert_no_enqueued_emails do
          [ {}, { paypal_recipient_type: type, identifier: "TestClimber" }, { identifier: identifier },
            { identifier: "4155550123" }, { identifier: "paypal.me/test" }, { identifier: "a" * 21 },
            { identifier: "abc?redirect=123" } ].each do |changes|
            patch path, params: { payout_destination: { wallet: "paypal", consent: "1" }.merge(changes) }
            assert_response :unprocessable_entity
            assert_select "#payout-identifier-error", text: /PayPal (handle|account|email address)/
            assert_equal before, destination.reload.notification_settings
          end
        end
      end
      patch path, params: { payout_destination: { wallet: "paypal", identifier: "@" + "A" * 20, consent: "1" } }
      assert_response :redirect
      assert_equal [ "PAYPAL_ME", "A" * 20 ], [ destination.reload.recipient_type, destination.identifier ]
    end
  end

  test "only authorized current payable requests resolve a PayPal.Me link" do
    log_in_as(@finance)
    destination = @member.create_payout_destination!(wallet: "paypal", paypal_recipient_type: "PAYPAL_ME",
      identifier: "Sample42", confirmed_at: Time.current)
    destination.update_column(:identifier, "@Sample42")
    path = paypal_me_admin_reimbursement_request_path(@expense)
    headers = { "X-Reimbursement-Version" => @expense.reload.payment_link_version }
    get path, headers: headers, as: :json
    assert_response :success
    assert_includes response.headers["Cache-Control"], "no-store"
    assert_equal({ "recipient" => "Sample42", "amount" => "14.05" }, response.parsed_body)
    get venmo_admin_reimbursement_request_path(@expense), headers: headers, as: :json
    assert_response :forbidden
    destination.update!(identifier: "Different42")
    get path, headers: headers, as: :json
    assert_response :conflict
    @finance.roles = [ roles(:trip_admin) ]
    get path, headers: headers, as: :json
    assert_response :forbidden
    @finance.roles = [ roles(:platform_admin) ]
    headers = { "X-Reimbursement-Version" => @expense.reload.payment_link_version }
    @expense.update!(fees_paid: "10")
    get path, headers: headers, as: :json
    assert_response :conflict
    @expense.withdrawn!
    get path, headers: headers, as: :json
    assert_response :forbidden
  end

  test "PayPal.Me blocks automated review and queue even with a prior token, manual records still work" do
    log_in_as(@finance)
    site = campsites(:yosemite_a)
    site.update!(registered_by: @member, registration_fee: "25")
    destination = @member.create_payout_destination!(wallet: "paypal", identifier: "legacy@example.test", confirmed_at: Time.current)
    with_paypal_env do
      payments = [ @expense, site ].map { |subject| CampsiteReimbursementPayment.new(subject, @finance) }
      tokens = payments.map { |payment| payment.review.last }
      destination.update!(paypal_recipient_type: "PAYPAL_ME", identifier: "Climber42")
      assert_no_enqueued_jobs do
        assert_no_difference "CampsiteReimbursementAttempt.count" do
          payments.zip(tokens).each do |payment, token|
            assert_raises(CampsiteReimbursementPayment::Unavailable) { payment.review }
            assert_raises(CampsiteReimbursementPayment::Unavailable) { payment.queue!(token) }
          end
          get edit_admin_reimbursement_request_path(@expense)
          assert_select "a", text: "Review & Send Reimbursement", count: 0
          assert_select "button", text: "Record manual reimbursement"
          assert_select "button", text: "Open PayPal and pay", count: 1
          attempt = CampsiteReimbursementAttempt.new(method: "paypal", paypal_recipient_type: "PAYPAL_ME", source: "paypal")
          assert_raises(PaypalClient::Error) { PaypalPayoutsClient.new.create_payout(attempt) }
        end
        patch record_manual_reimbursement_admin_reimbursement_request_path(@expense), params: {
          manual_version: @expense.reload.manual_reimbursement_version, manual_reimbursement: {
            registration_reimbursed_by_id: @finance.id, registration_reimbursement_method: "paypal", registration_reimbursed_at: Date.current.iso8601
          }
        }
        assert @expense.reload.paid?
        assert_equal "manual", @expense.reimbursement_attempt.source
      end
    end
  end
end

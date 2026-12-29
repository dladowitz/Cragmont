require "test_helper"
require_relative "../../support/paypal_payout_test_helper"

class Admin::UserPayoutDestinationsControllerTest < ActionDispatch::IntegrationTest
  include ActionMailer::TestHelper
  include PaypalPayoutTestHelper

  setup do
    @member = users(:sam)
    @member.update!(member: true)
    @finance = User.create!(first_name: "Finley", last_name: "Finance", email: "finance@example.test", password: "password")
    assign_role(@finance, :finance_admin)
  end

  test "finance can find users and edit their reimbursement accounts without editing users" do
    destination = @member.create_payout_destination!(wallet: "paypal", identifier: "old-wallet@example.test", confirmed_at: 1.day.ago)
    log_in_as(@finance)

    get admin_users_url
    assert_response :success
    assert_select "a[href='#{admin_user_path(@member)}']", text: @member.full_name
    assert_select "a", text: "New user", count: 0
    refute_includes response.body, destination.identifier

    get admin_user_url(@member)
    assert_response :success
    assert_select "a[href=?]", financial_activity_admin_user_path(@member)
    assert_select "a", text: "Edit user", count: 0
    refute_includes response.body, destination.identifier
    get financial_activity_admin_user_url(@member)
    assert_response :success
    assert_select ".payout-destination-value", text: "PayPal · old-wallet@example.test"
    assert_select "a[href='#{edit_admin_user_payout_destination_path(@member)}']", text: "Manage reimbursement account"
    assert_select "a", text: "Edit user", count: 0

    get edit_admin_user_payout_destination_url(@member)
    assert_response :success
    assert_select "input[type=text][value='old-wallet@example.test']", count: 0
    assert_select ".payout-paypal-hint", text: /saved PayPal account is unchanged/
    assert_select "select[name='payout_destination[paypal_recipient_type]'] option[value=PAYPAL_ID]", count: 0

    campsite = campsites(:yosemite_a)
    campsite.update!(registered_by: @member, registration_fee: "84.25")
    with_paypal_env do
      payment = CampsiteReimbursementPayment.new(campsite, @finance)
      _, token = payment.review
      attempt = payment.queue!(token)
      assert_enqueued_emails 1 do
        patch admin_user_payout_destination_url(@member), params: { payout_destination: {
          wallet: "paypal", paypal_recipient_type: "PAYPAL_ME", identifier: " @Climber42 ", confirmed_at: Time.current, user_id: @finance.id
        } }
      end
      assert_redirected_to financial_activity_admin_user_url(@member)
      assert_equal [ "PAYPAL_ME", "Climber42" ], [ destination.reload.recipient_type, destination.identifier ]
      assert_in_delta Time.current.to_f, destination.confirmed_at.to_f, 5
      assert_nil @finance.payout_destination
      assert_equal "old-wallet@example.test", attempt.reload.destination_identifier
      assert_equal "EMAIL", attempt.recipient_type
      refute_includes enqueued_jobs.last.fetch(:args).to_json, destination.identifier

      other_campsite = campsites(:yosemite_b)
      other_campsite.update!(registered_by: @member, registration_fee: "90")
      other_payment = CampsiteReimbursementPayment.new(other_campsite, @finance)
      assert_raises(CampsiteReimbursementPayment::Unavailable) { other_payment.review }

      destination.update!(paypal_recipient_type: "EMAIL", identifier: "later-wallet@example.test")
      deliver_enqueued_emails
      notification = ActionMailer::Base.deliveries.last
      assert_equal [ @member.email ], notification.to
      assert_equal "Your Cragmont payout information was updated", notification.subject
      text = notification.text_part.body.decoded
      assert_includes text, "PayPal: @Climber42"
      assert_includes text, "Before: PayPal: old-wallet@example.test (Email address)"
      assert_includes text, "After: PayPal: @Climber42 (PayPal.Me handle)"
      assert_includes text, edit_profile_payout_destination_path
      refute_includes text, "later-wallet@example.test"
      html = Nokogiri::HTML(notification.html_part.body.decoded)
      assert_includes html.css(".email-header").text, "Cragmont"
      assert_includes html.css(".email-body").text, "Climber42"
      refute_includes html.css(".email-body").text, "later-wallet@example.test"
      assert_equal "Edit reimbursement account", html.at_css("a[href$='#{edit_profile_payout_destination_path}']").text
    end
  end

  test "super admins can add an account and unchanged or invalid edits keep consent" do
    users(:alex).roles = [ roles(:platform_admin) ]
    log_in_as(users(:alex))
    get edit_admin_user_payout_destination_url(@member)
    assert_select "select#payout_destination_venmo_recipient_type" do
      assert_select "option[value=USER_HANDLE]", text: "Handle"
      assert_select "option[value=EMAIL]", text: "Email address"
      assert_select "option[value=PHONE]", text: "US mobile number"
    end
    patch admin_user_payout_destination_url(@member), params: {
      payout_destination: { wallet: "venmo", venmo_recipient_type: "EMAIL", identifier: "new-wallet@example.test" }
    }
    assert_redirected_to financial_activity_admin_user_url(@member)
    destination = @member.reload.payout_destination
    assert_equal [ "EMAIL", "new-wallet@example.test" ], [ destination.venmo_recipient_type, destination.identifier ]
    assert destination.confirmed_at
    destination.update!(confirmed_at: 1.day.ago)
    confirmed_at = destination.confirmed_at

    assert_no_enqueued_emails do
      patch admin_user_payout_destination_url(@member), params: {
        payout_destination: { wallet: "venmo", venmo_recipient_type: "EMAIL", identifier: " new-wallet@example.test " }
      }
      assert_redirected_to financial_activity_admin_user_url(@member)
      assert_equal confirmed_at, destination.reload.confirmed_at

      patch admin_user_payout_destination_url(@member), params: {
        payout_destination: { wallet: "venmo", venmo_recipient_type: "USER_HANDLE", identifier: "@new-wallet!" }
      }
      assert_response :unprocessable_entity
      assert_select "#payout-identifier-error", text: /Enter your Venmo handle—for example, @ahonnold/
      assert_equal [ "EMAIL", "new-wallet@example.test", confirmed_at ],
        [ destination.reload.venmo_recipient_type, destination.identifier, destination.confirmed_at ]
    end
  end

  test "finance can paste or type a handle for either provider" do
    log_in_as(@finance)
    %w[venmo paypal].each do |wallet|
      fields = { wallet: wallet }
      previous = @member.reload.payout_destination&.notification_settings
      %w[bad.input wallet@example.com].each do |identifier|
        patch admin_user_payout_destination_path(@member), params: { payout_destination: fields.merge(identifier: identifier) }
        assert_response :unprocessable_entity
        assert_select "#payout-identifier-error", text: /handle—for example, @ahonnold/
        assert_select "#payout_destination_identifier[value=?]", identifier
        assert_equal [ previous ], [ @member.reload.payout_destination&.notification_settings ]
      end
      patch admin_user_payout_destination_path(@member), params: { payout_destination: fields.merge(identifier: wallet == "paypal" ? "Climber42" : "@Climber42") }
      assert_redirected_to financial_activity_admin_user_path(@member)
      destination = @member.reload.payout_destination
      assert_equal [ wallet, "Climber42" ], [ destination.wallet, destination.identifier ]
    end
  end

  test "finance can remove a saved account without changing a queued payout" do
    @member.create_payout_destination!(wallet: "paypal", identifier: "old-wallet@example.test", confirmed_at: Time.current)
    log_in_as(@finance)

    get edit_admin_user_payout_destination_url(@member)
    assert_response :success
    assert_select "button[aria-controls=remove-account]", "Remove reimbursement account"
    assert_select "[data-turbo-confirm]", count: 0
    assert_select "dialog#remove-account form[action=?]", admin_user_payout_destination_path(@member) do
      assert_select "input[name=_method][value=delete]"
      assert_select "input[type=submit][value='Remove account']"
    end

    campsite = campsites(:yosemite_a)
    campsite.update!(registered_by: @member, registration_fee: "84.25")
    with_paypal_env do
      payment = CampsiteReimbursementPayment.new(campsite, @finance)
      _, token = payment.review
      attempt = payment.queue!(token)

      assert_enqueued_emails 1 do
        2.times do
          delete admin_user_payout_destination_url(@member)
          assert_response :see_other
          assert_redirected_to financial_activity_admin_user_url(@member)
        end
      end
      assert_nil @member.reload.payout_destination
      assert_equal "old-wallet@example.test", attempt.reload.destination_identifier
    end

    deliver_enqueued_emails
    notification = ActionMailer::Base.deliveries.last
    assert_equal [ @member.email ], notification.to
    assert_equal "Your Cragmont reimbursement account was removed", notification.subject
    assert_includes notification.text_part.body.decoded, "Before: PayPal: old-wallet@example.test (Email address)"
    assert_includes notification.text_part.body.decoded, "After: No reimbursement account"
    html = Nokogiri::HTML(notification.html_part.body.decoded)
    assert_includes html.css(".email-header").text, "Cragmont"
    assert_equal "Manage reimbursement account", html.at_css("a[href$='#{edit_profile_payout_destination_path}']").text
    assert_includes notification.text_part.body.decoded, edit_profile_payout_destination_path

    get edit_admin_user_payout_destination_url(@member)
    assert_response :success
    assert_select ".payout-destination-remove", count: 0
  end

  test "other admins and members cannot see or modify another reimbursement account" do
    destination = users(:alex).create_payout_destination!(wallet: "venmo", identifier: "private-wallet", confirmed_at: Time.current)
    assign_role(@member, :trip_admin)
    log_in_as(@member)

    get admin_user_url(users(:alex))
    assert_response :success
    refute_includes response.body, destination.identifier
    assert_select "a", text: "Manage reimbursement account", count: 0
    get edit_admin_user_payout_destination_url(users(:alex), format: :json)
    assert_response :forbidden
    patch admin_user_payout_destination_url(users(:alex), format: :json), params: {
      payout_destination: { wallet: "venmo", identifier: "other-wallet" }
    }
    assert_response :forbidden
    delete admin_user_payout_destination_url(users(:alex), format: :json)
    assert_response :forbidden
    assert_equal "private-wallet", destination.reload.identifier

    delete session_url
    get edit_admin_user_payout_destination_url(users(:alex))
    assert_redirected_to new_session_url
  end
end

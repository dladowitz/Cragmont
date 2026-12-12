require "test_helper"

class ProfilePayoutDestinationsControllerTest < ActionDispatch::IntegrationTest
  include ActionMailer::TestHelper

  test "only the account owner can manage a confirmed destination and see it on Reimbursements" do
    get profile_url
    assert_redirected_to new_session_url
    get edit_profile_payout_destination_url
    assert_redirected_to new_session_url(return_to: edit_profile_payout_destination_path)
    follow_redirect!
    assert_select "input[name=return_to][value='#{edit_profile_payout_destination_path}']"
    post session_url, params: { email: users(:alex).email, password: "password", return_to: edit_profile_payout_destination_path }
    assert_redirected_to edit_profile_payout_destination_url
    get edit_profile_payout_destination_url
    assert_response :success
    assert_select "legend .required-marker", count: 1
    assert_select "label .required-marker", count: 4
    assert_select "select[name='payout_destination[venmo_recipient_type]']" do
      assert_select "option[value=USER_HANDLE][selected]", text: "Handle"
      assert_select "option[value=EMAIL]", text: "Email address"
      assert_select "option[value=PHONE]", text: "US mobile number"
    end
    assert_select "select[name='payout_destination[paypal_recipient_type]']" do
      assert_select "option[value=EMAIL][selected]", text: "Email address"
      assert_select "option[value=PHONE]", text: "Phone number"
      assert_select "option[value=PAYPAL_ID]", count: 0
    end
    assert_select "#payout-identifier-hint .payout-venmo-hint", text: /Enter your Venmo handle without the @ symbol/
    assert_select "#payout-identifier-hint + input[aria-describedby=payout-identifier-hint]"

    assert_enqueued_emails 1 do
      patch profile_payout_destination_url, params: {
        payout_destination: { wallet: "venmo", identifier: " Alex-private ", consent: "1", user_id: users(:sam).id }
      }
    end
    assert_redirected_to reimbursements_url
    destination = users(:alex).payout_destination.reload
    assert_equal "Alex-private", destination.identifier
    assert destination.confirmed_at
    assert_nil users(:sam).payout_destination
    ciphertext = PayoutDestination.connection.select_value("SELECT identifier FROM payout_destinations WHERE id = #{destination.id}")
    refute_includes ciphertext, "Alex-private"
    follow_redirect!
    assert_select ".payout-destination-value", text: "Venmo · Alex-private"

    get edit_profile_payout_destination_url
    assert_select "a[href='#{reimbursements_path}']", text: "Cancel"
    assert_select "input[value='Alex-private']"
    assert_select "input[type=checkbox][name='payout_destination[consent]'][checked]", count: 0
    assert_enqueued_emails(1) { delete profile_payout_destination_url }
    assert_redirected_to reimbursements_url
    assert_nil users(:alex).reload.payout_destination

    deliver_enqueued_emails
    notification = ActionMailer::Base.deliveries.last
    assert_includes notification.text_part.body.decoded, reimbursements_path
    html = Nokogiri::HTML(notification.html_part.body.decoded)
    assert_includes html.at_css(".email-header").text, "Cragmont"
    assert_equal "Review your reimbursement account", html.at_css("a[href$='#{reimbursements_path}']").text
  end

  test "queued emails compare the settings at each change without storing plaintext identifiers" do
    log_in_as(users(:alex))
    patch profile_payout_destination_url, params: {
      payout_destination: { wallet: "venmo", identifier: "Alex-private", consent: "1" }
    }
    patch profile_payout_destination_url, params: {
      payout_destination: { wallet: "paypal", identifier: "new@example.com", consent: "1" }
    }
    delete profile_payout_destination_url
    queued_arguments = enqueued_jobs.pluck(:args).to_json
    refute_includes queued_arguments, "Alex-private"
    refute_includes queued_arguments, "new@example.com"

    deliver_enqueued_emails
    none = "No reimbursement account"
    venmo = "Venmo: Alex-private (Handle)"
    paypal = "PayPal: new@example.com (Email address)"
    assert_equal 3, ActionMailer::Base.deliveries.size
    [ [ none, venmo ], [ venmo, paypal ], [ paypal, none ] ].each_with_index do |(before, after), index|
      email = ActionMailer::Base.deliveries[index]
      assert_equal [ users(:alex).email ], email.to
      assert_includes email.text_part.body.decoded, "Before: #{before}\nAfter: #{after}"
      body = Nokogiri::HTML(email.html_part.body.decoded).at_css(".email-body").text.squish
      assert_includes body, "Before #{before} After #{after}"
    end
  end

  test "wrong identifier and missing consent leave the current verified destination intact" do
    log_in_as(users(:alex))
    destination = users(:alex).create_payout_destination!(wallet: "paypal", identifier: "wallet@example.com", confirmed_at: 1.day.ago)

    assert_no_enqueued_emails do
      patch profile_payout_destination_url, params: { payout_destination: { wallet: "paypal", identifier: "new@example.com", consent: "0" } }
      assert_response :unprocessable_entity
      assert_select "input[type=checkbox][aria-invalid=true][aria-describedby=payout-consent-error]"
      assert_select "input[type=checkbox][name='payout_destination[consent]'][checked]", count: 0
      assert_select "#payout-consent-error", text: "Check the box to confirm your payout destination."
      patch profile_payout_destination_url, params: { payout_destination: { wallet: "venmo", identifier: "new@example.com", consent: "1" } }
      assert_response :unprocessable_entity
      assert_select "input[type=text][aria-invalid=true][aria-describedby~=payout-identifier-error][value='new@example.com']"
      assert_select "input[type=checkbox][name='payout_destination[consent]'][checked]"
      assert_select "#payout-identifier-error", text: "Enter your Venmo handle without the @ symbol, like ahonnold."
      patch profile_payout_destination_url, params: {
        payout_destination: { wallet: "venmo", venmo_recipient_type: "PHONE", identifier: "+44 7700 900123", consent: "1" }
      }
      assert_response :unprocessable_entity
      assert_select "option[value=PHONE][selected]"
      assert_select "#payout-identifier-error", text: "Enter a US mobile number, like (415) 555-0123."
      patch profile_payout_destination_url, params: {
        payout_destination: { wallet: "venmo", venmo_recipient_type: "PAYPAL_ID", identifier: "new@example.com", consent: "1" }
      }
      assert_response :unprocessable_entity
      assert_select "#payout-venmo-type-error", text: "Choose how to send to Venmo."
      patch profile_payout_destination_url, params: { payout_destination: { wallet: "paypal", identifier: "just-a-name", consent: "1" } }
      assert_response :unprocessable_entity
      assert_select "#payout-identifier-error", text: "Enter the email address for your PayPal account."
      patch profile_payout_destination_url, params: {
        payout_destination: { wallet: "paypal", paypal_recipient_type: "PAYPAL_ID", identifier: "ABCD2345EFGHJ", consent: "1" }
      }
      assert_response :unprocessable_entity
      assert_select "#payout-paypal-type-error", text: "Choose how to send to PayPal."
      patch profile_payout_destination_url, params: {
        payout_destination: { wallet: "paypal", paypal_recipient_type: "USER_HANDLE", identifier: "just-a-name", consent: "1" }
      }
      assert_response :unprocessable_entity
      assert_select "#payout-paypal-type-error", text: "Choose how to send to PayPal."
      patch profile_payout_destination_url, params: { payout_destination: { wallet: "other", identifier: "new@example.com", consent: "1" } }
      assert_response :unprocessable_entity
      assert_select "fieldset[aria-invalid=true][aria-describedby=payout-wallet-error] #payout-wallet-error", text: "Choose Venmo or PayPal."
      assert_select "#payout-identifier-error", count: 0
    end
    assert_equal "wallet@example.com", destination.reload.identifier
  end
end

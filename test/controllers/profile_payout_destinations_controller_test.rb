require "test_helper"

class ProfilePayoutDestinationsControllerTest < ActionDispatch::IntegrationTest
  include ActionMailer::TestHelper

  test "only the account owner can manage a confirmed destination and see it on their profile" do
    get profile_url
    assert_redirected_to new_session_url
    get edit_profile_payout_destination_url
    assert_redirected_to new_session_url
    log_in_as(users(:alex))
    get edit_profile_payout_destination_url
    assert_response :success
    assert_select "legend .required-marker", count: 1
    assert_select "label .required-marker", count: 2
    assert_select "#payout-identifier-hint", text: /Venmo requires a handle: @ahonnold\s*PayPal requires an email address: ahonnold@gmail\.com/
    assert_select "#payout-identifier-hint + input[aria-describedby=payout-identifier-hint]"

    assert_enqueued_emails 1 do
      patch profile_payout_destination_url, params: {
        payout_destination: { wallet: "venmo", identifier: " @Alex-private ", consent: "1", user_id: users(:sam).id }
      }
    end
    assert_redirected_to profile_url
    destination = users(:alex).payout_destination.reload
    assert_equal "@Alex-private", destination.identifier
    assert destination.confirmed_at
    assert_nil users(:sam).payout_destination
    ciphertext = PayoutDestination.connection.select_value("SELECT identifier FROM payout_destinations WHERE id = #{destination.id}")
    refute_includes ciphertext, "Alex-private"
    follow_redirect!
    assert_select ".payout-destination-value", text: "Venmo · @Alex-private"

    get edit_profile_payout_destination_url
    assert_select "input[value='@Alex-private']"
    assert_select "input[type=checkbox][name='payout_destination[consent]'][checked]", count: 0
    assert_enqueued_emails(1) { delete profile_payout_destination_url }
    assert_nil users(:alex).reload.payout_destination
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
      assert_select "#payout-identifier-error", text: "Enter a Venmo handle starting with @, like @ahonnold."
      patch profile_payout_destination_url, params: { payout_destination: { wallet: "paypal", identifier: "just-a-name", consent: "1" } }
      assert_response :unprocessable_entity
      assert_select "#payout-identifier-error", text: "Enter the email address for your PayPal account."
      patch profile_payout_destination_url, params: { payout_destination: { wallet: "other", identifier: "new@example.com", consent: "1" } }
      assert_response :unprocessable_entity
      assert_select "fieldset[aria-invalid=true][aria-describedby=payout-wallet-error] #payout-wallet-error", text: "Choose Venmo or PayPal."
      assert_select "#payout-identifier-error", count: 0
    end
    assert_equal "wallet@example.com", destination.reload.identifier
  end
end

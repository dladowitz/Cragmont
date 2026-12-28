require "test_helper"

class ProfilePayoutDestinationsControllerTest < ActionDispatch::IntegrationTest
  include ActionMailer::TestHelper

  test "PayPal emails need a domain ending and support short and long suffixes" do
    member = users(:sam)
    log_in_as(member)
    fields = { wallet: "paypal", paypal_recipient_type: "EMAIL", consent: "1" }
    %w[alex@example alex@example. alex@example.x alex@example.123].each do |email|
      patch profile_payout_destination_path, params: { payout_destination: fields.merge(identifier: email) }
      assert_response :unprocessable_entity
      assert_select "#payout-identifier-error", text: /complete PayPal email/
      assert_nil member.reload.payout_destination
    end
    %w[alex@example.co.uk alex@example.technology alex@example.COM].each do |email|
      patch profile_payout_destination_path, params: { payout_destination: fields.merge(identifier: email) }
      assert_redirected_to reimbursements_path
      assert_equal email, member.reload.payout_destination.identifier
    end
  end

  test "both wallets accept pasted and bare handles and save the bare payout recipient" do
    member = users(:sam)
    log_in_as(member)
    %w[venmo paypal].each do |wallet|
      fields = { wallet: wallet, consent: "1" }
      patch profile_payout_destination_path, params: { payout_destination: fields.merge(identifier: " @Climber42 ") }
      assert_redirected_to reimbursements_path
      destination = member.reload.payout_destination
      assert_equal "Climber42", destination.identifier
      assert_no_enqueued_emails do
        get edit_profile_payout_destination_path
        assert_select "#payout_destination_identifier[value='Climber42'][placeholder='ahonnold']"
        patch profile_payout_destination_path, params: { payout_destination: fields.merge(identifier: "Climber42") }
        assert_redirected_to reimbursements_path
        assert_equal "Climber42", destination.reload.identifier
        too_long = "@" + "a" * (wallet == "paypal" ? 21 : 64)
        [ "@", "@invalid!", too_long ].each do |handle|
          patch profile_payout_destination_path, params: { payout_destination: fields.merge(identifier: handle) }
          assert_response :unprocessable_entity
          assert_select "#payout-identifier-error", text: /handle—for example, @ahonnold/
          assert_select "#payout_destination_identifier[value=?]", handle.delete_prefix("@")
          assert_equal "Climber42", destination.reload.identifier
        end
      end
      destination.update_column(:identifier, "@Climber42")
      get edit_profile_payout_destination_path
      assert_select "#payout_destination_identifier[value='Climber42'][placeholder='ahonnold']"
      assert_select ".payout-handle-prefix:not([hidden])", text: "@"
      assert_equal "Climber42", destination.reload.identifier_for_payout
    end
  end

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
    assert_select "label .required-marker", count: 3
    assert_select "select[name='payout_destination[venmo_recipient_type]']", count: 0
    assert_select "input[type=hidden][name='payout_destination[venmo_recipient_type]'][value=USER_HANDLE]"
    assert_select "label[for=payout_destination_identifier] .payout-venmo-hint", text: "Venmo handle"
    assert_select "#payout_destination_identifier[required]"
    assert_select "select#payout_destination_paypal_recipient_type[required] option", count: 3
    assert_select "#payout_destination_paypal_recipient_type option[selected][value=PAYPAL_ME]"
    assert_select "label .payout-paypal-hint", text: "Handle"
    assert_select "#payout-identifier-hint .payout-venmo-hint", text: "Enter your Venmo handle—for example, @ahonnold."
    assert_select "#payout-identifier-hint + .payout-identifier-input input[aria-describedby=payout-identifier-hint]"

    assert_enqueued_emails 1 do
      patch profile_payout_destination_url, params: {
        payout_destination: { wallet: "venmo", identifier: " @Alex-private ", consent: "1", user_id: users(:sam).id }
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
    assert_select ".payout-destination-value", text: "Venmo: @Alex-private" do
      assert_select "strong", text: "Venmo:"
    end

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

  test "self-service accepts only Venmo handles for participants without membership" do
    participant = users(:sam)
    log_in_as(participant)
    assert_no_enqueued_emails do
      [
        { venmo_recipient_type: "EMAIL", identifier: "wallet@example.test" },
        { venmo_recipient_type: "PHONE", identifier: "4155550123" },
        { venmo_recipient_type: "PHONE", identifier: "valid-handle" },
        { identifier: "wallet@example.test" },
        { identifier: "415-555-0123" },
        { venmo_recipient_type: "USER_HANDLE", identifier: "@4155550123" },
        { venmo_recipient_type: "USER_HANDLE", identifier: "+14155550123" }
      ].each do |attributes|
        patch profile_payout_destination_url, params: { payout_destination: attributes.merge(wallet: "venmo", consent: "1") }
        assert_response :unprocessable_entity
        assert_select "#payout-identifier-error", text: /handle/
        assert_select "input#payout_destination_identifier[aria-invalid=true]"
        if attributes[:identifier] == "@4155550123"
          assert_select "#payout_destination_identifier[value='4155550123']"
          assert_select "#payout-identifier-error", text: /instead of a phone number, for example, @ahonnold/
        end
        assert_select "select#payout_destination_venmo_recipient_type", count: 0
        assert_nil participant.reload.payout_destination
      end
    end

    patch profile_payout_destination_url, params: { payout_destination: { wallet: "venmo", identifier: "@summit-test", consent: "1" } }
    assert_redirected_to reimbursements_url
    destination = participant.reload.payout_destination
    assert_equal [ "USER_HANDLE", "summit-test" ], [ destination.recipient_type, destination.identifier ]
  end

  test "legacy Venmo destinations are kept until a replacement is confirmed" do
    participant = users(:sam)
    log_in_as(participant)
    destination = participant.build_payout_destination(wallet: "venmo", confirmed_at: 1.day.ago)
    { "EMAIL" => "legacy@example.test", "PHONE" => "+14155550123" }.each do |type, identifier|
      destination.update!(venmo_recipient_type: type, identifier: identifier)
      before = destination.reload.notification_settings
      confirmed_at = destination.confirmed_at
      assert_no_enqueued_emails do
        get edit_profile_payout_destination_url
        assert_select ".payout-venmo-hint", text: /Your saved Venmo account is unchanged/
        assert_select "#payout_destination_identifier[value]:not([value=''])", count: 0
        assert_not_includes response.body, identifier
        [ {}, { venmo_recipient_type: type, identifier: identifier }, { identifier: identifier } ].each do |attributes|
          patch profile_payout_destination_url, params: { payout_destination: attributes.merge(wallet: "venmo", consent: "1") }
          assert_response :unprocessable_entity
          assert_select "#payout-identifier-error", text: /handle/
          assert_equal before, destination.reload.notification_settings
          assert_equal confirmed_at, destination.confirmed_at
        end
      end
      assert_enqueued_emails 1 do
        patch profile_payout_destination_url, params: { payout_destination: { wallet: "venmo", identifier: "@new-handle", consent: "1" } }
      end
      assert_redirected_to reimbursements_url
      assert_equal [ "USER_HANDLE", "new-handle" ], [ destination.reload.recipient_type, destination.identifier ]
    end
  end

  test "queued emails compare the settings at each change without storing plaintext identifiers" do
    log_in_as(users(:alex))
    patch profile_payout_destination_url, params: {
      payout_destination: { wallet: "venmo", identifier: "@Alex-private", consent: "1" }
    }
    patch profile_payout_destination_url, params: {
      payout_destination: { wallet: "paypal", identifier: "@NewClimber42", consent: "1" }
    }
    delete profile_payout_destination_url
    queued_arguments = enqueued_jobs.pluck(:args).to_json
    refute_includes queued_arguments, "Alex-private"
    refute_includes queued_arguments, "NewClimber42"

    deliver_enqueued_emails
    none = "No reimbursement account"
    venmo = "Venmo: @Alex-private (Handle)"
    paypal = "PayPal: @NewClimber42 (PayPal.Me handle)"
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
      assert_select "#payout-identifier-error", text: /Enter your Venmo handle—for example, @ahonnold/
      patch profile_payout_destination_url, params: {
        payout_destination: { wallet: "venmo", venmo_recipient_type: "PHONE", identifier: "+44 7700 900123", consent: "1" }
      }
      assert_response :unprocessable_entity
      assert_select "option[value=PHONE][selected]", count: 0
      assert_select "#payout-identifier-error", text: /Venmo requires a handle/
      patch profile_payout_destination_url, params: {
        payout_destination: { wallet: "venmo", venmo_recipient_type: "PAYPAL_ID", identifier: "new@example.com", consent: "1" }
      }
      assert_response :unprocessable_entity
      assert_select "#payout-identifier-error", text: /Venmo requires a handle/
      patch profile_payout_destination_url, params: { payout_destination: { wallet: "paypal", identifier: "just-a-name", consent: "1" } }
      assert_response :unprocessable_entity
      assert_select "#payout-identifier-error", text: /PayPal handle/
      patch profile_payout_destination_url, params: {
        payout_destination: { wallet: "paypal", paypal_recipient_type: "PAYPAL_ID", identifier: "ABCD2345EFGHJ", consent: "1" }
      }
      assert_response :unprocessable_entity
      assert_select "#payout-identifier-error", text: /PayPal handle/
      patch profile_payout_destination_url, params: {
        payout_destination: { wallet: "paypal", paypal_recipient_type: "USER_HANDLE", identifier: "just-a-name", consent: "1" }
      }
      assert_response :unprocessable_entity
      assert_select "#payout-identifier-error", text: /PayPal handle/
      patch profile_payout_destination_url, params: { payout_destination: { wallet: "other", identifier: "new@example.com", consent: "1" } }
      assert_response :unprocessable_entity
      assert_select "fieldset[aria-invalid=true][aria-describedby=payout-wallet-error] #payout-wallet-error", text: "Choose Venmo or PayPal."
      assert_select "#payout-identifier-error:not([hidden])", count: 0
    end
    assert_equal "wallet@example.com", destination.reload.identifier
  end
end

require "test_helper"

class Admin::RequesterAccountsTest < ActionDispatch::IntegrationTest
  setup do
    @member = users(:sam)
    @admin = users(:alex)
    @admin.create_payout_destination!(wallet: "venmo", identifier: "admin-only", confirmed_at: Time.current)
    @expense = @member.reimbursement_requests.create!(request_type: "club_expense", expense_date: "2026-06-30",
      paid_to: "Summit Market", description: "Dinner supplies", fees_paid: "14.05")
    @reservation = @member.reimbursement_requests.create!(campground: campgrounds(:hidden_valley),
      arrival_date: "2026-07-01", checkout_date: "2026-07-03", fees_paid: "55.25",
      field_confirmations: ReimbursementRequest::REVIEW_FIELDS.index_with { @admin.id })
  end

  test "Venmo details actions resolve current payment details privately for finance and super admins only" do
    destination = @member.create_payout_destination!(wallet: "venmo", identifier: "test-recipient", confirmed_at: Time.current)
    @reservation.update!(campsite_number: "Campsite #204")
    [ :finance_admin, :platform_admin ].each do |role|
      @admin.roles = [ roles(role) ]
      log_in_as(@admin)
      get admin_reimbursement_requests_path
      assert_select ".confirmation-actions a", text: "View details to pay or record reimbursement", count: 2
      assert_select ".confirmation-actions button, [data-version], .venmo-payment-action", count: 0
      assert_not_includes response.body, destination.identifier
      assert_not_includes response.body, "account.venmo.com"
      assert_not_includes response.body, "recipients="
      assert_not_includes response.body, "Cragmont Climbing:"
      assert_no_difference "CampsiteReimbursementAttempt.count" do
        { @reservation => [ "55.25", "Cragmont Climbing: Hidden Valley campsite 204 / July 1st - July 3rd, 2026" ],
          @expense => [ "14.05", "Cragmont Climbing: Dinner supplies" ] }.each do |record, (amount, note)|
          path = venmo_admin_reimbursement_request_path(record)
          get edit_admin_reimbursement_request_path(record)
          assert_venmo_guidance(prefill: true)
          assert_select ".venmo-payment-action button[data-url=?]", path, text: "Open Venmo and pay", count: 1
          assert_not_includes response.body, "recipients="
          assert_not_includes response.body, "Venmo note"
          assert_select ".finance-payment > dl .requester-amount + .requester-description dt", text: "Description"
          assert_select "[data-reimbursement-copy-target=description]", text: note, count: 1
          assert_select "button[aria-label='Copy description'][title='Copy description'][type=button] svg[aria-hidden=true]", count: 1
          assert_select "dialog .requester-description", count: 0
          assert_select ".admin-expense-details dt", text: "Description", count: 1 if record.club_expense?
          version = css_select(".venmo-payment-action button").first["data-version"]
          get path, headers: { "X-Reimbursement-Version" => version }, as: :json
          assert_response :success
          assert_includes response.headers["Cache-Control"], "no-store"
          assert_equal({ "recipient" => destination.identifier, "amount" => amount, "note" => note }, response.parsed_body)
          assert record.reload.pending?
        end
      end
    end
    path = venmo_admin_reimbursement_request_path(@reservation)
    [ :trip_admin, :super_admin, :technical_admin ].each do |role|
      @admin.roles = [ roles(role) ]
      get path, headers: { "X-Reimbursement-Version" => @reservation.payment_link_version }, as: :json
      assert_response :forbidden
      assert_not_includes response.body, destination.identifier
    end
  end

  test "Venmo uses the displayed cancellation fee description and rejects stale campsite details" do
    log_in_as(assign_role(@admin, :finance_admin))
    @member.create_payout_destination!(wallet: "venmo", identifier: "JulesEichorn", confirmed_at: Time.current)
    site = campsites(:yosemite_a)
    site.update!(registered_by: @member)
    cancellation = site.create_campsite_cancellation!(holder: @member, requested_by: @admin,
      reimbursed_cents: 0, estimated_cents: 0, confirmed_at: Time.current)
    fee = @member.reimbursement_requests.create!(request_type: :club_expense, campsite_cancellation: cancellation,
      description: "Campsite cancellation fee · #{cancellation.fee_label}", expense_date: PacificTime.date(cancellation.confirmed_at), fees_paid: "10.00")
    path = venmo_admin_reimbursement_request_path(fee)
    get edit_admin_reimbursement_request_path(fee)
    note = "Cragmont Climbing: Campsite cancellation fee – Upper Pines campsite A12 / June 12th - June 15th, 2026"
    assert_select "[data-reimbursement-copy-target=description]", text: note, count: 1
    headers = { "X-Reimbursement-Version" => css_select(".venmo-payment-action button").first["data-version"] }
    get path, headers: headers, as: :json
    assert_response :success
    assert_equal({ "recipient" => "JulesEichorn", "amount" => "10.00", "note" => note }, response.parsed_body)

    site.campground.update!(name: "Lower Pines")
    get path, headers: headers, as: :json
    assert_response :conflict
    get edit_admin_reimbursement_request_path(fee)
    headers["X-Reimbursement-Version"] = css_select(".venmo-payment-action button").first["data-version"]
    site.touch
    get path, headers: headers, as: :json
    assert_response :conflict
  end

  test "Venmo details actions reject stale accounts and requests and never put phones or emails into a prefill" do
    log_in_as(assign_role(@admin, :finance_admin))
    path = venmo_admin_reimbursement_request_path(@expense)
    destination = @member.create_payout_destination!(wallet: "venmo", identifier: "test-recipient", confirmed_at: Time.current)
    original = @expense.reload.payment_link_version
    get path, as: :json
    assert_response :conflict
    @expense.update!(fees_paid: "14.06")
    get path, headers: { "X-Reimbursement-Version" => original }, as: :json
    assert_response :conflict
    version = @expense.reload.payment_link_version
    destination.update!(identifier: "updated-recipient")
    get path, headers: { "X-Reimbursement-Version" => version }, as: :json
    assert_response :conflict
    { "PHONE" => "+14155550123", "EMAIL" => "test@example.test" }.each do |type, identifier|
      destination.update!(venmo_recipient_type: type, identifier: identifier)
      get edit_admin_reimbursement_request_path(@expense)
      assert_select ".venmo-payment-action button", count: 1
      assert_venmo_guidance(prefill: false)
      assert_select ".finance-payment > dl .requester-account dt", text: type.capitalize
      get edit_admin_reimbursement_request_path(@reservation)
      assert_select ".requester-description [aria-label='Copy description']", count: 1
      assert_not_includes response.body, "pre-filled"
      get path, headers: { "X-Reimbursement-Version" => @expense.reload.payment_link_version }, as: :json
      assert_response :success
      assert_equal({}, response.parsed_body)
    end
  end

  test "unpayable rows and non Venmo accounts cannot use the Venmo shortcut" do
    log_in_as(assign_role(@admin, :finance_admin))
    reject_action = lambda do |record|
      get edit_admin_reimbursement_request_path(record)
      assert_select ".venmo-payment-action, .requester-note, [aria-label='Copy note']", count: 0
      get venmo_admin_reimbursement_request_path(record), headers: { "X-Reimbursement-Version" => record.reload.payment_link_version }, as: :json
      assert_response :forbidden
    end
    reject_action.call(@expense)
    destination = @member.create_payout_destination!(wallet: "paypal", identifier: "test@example.test", confirmed_at: Time.current)
    reject_action.call(@expense)
    destination.update!(wallet: "venmo", identifier: "test-climber")
    # Persisted destinations require a confirmation timestamp at the database level.
    @expense.reload.user.payout_destination.confirmed_at = nil
    assert_not ReimbursementRequestPolicy.new(@admin, @expense).open_venmo?
    @reservation.update!(field_confirmations: {})
    reject_action.call(@reservation)
    %w[denied withdrawn paid].each do |status|
      @expense.update!(status: status, denial_reason: ("Duplicate" if status == "denied"))
      reject_action.call(@expense)
    end
    @expense.pending!
    @expense.create_campsite_reimbursement!.attempts.create!(source: "paypal", method: "venmo", status: "processing",
      amount_cents: 1405, expense_date: @expense.expense_date, expense_description: @expense.description)
    reject_action.call(@expense)
  end

  test "authorized reviewers see the requester's account only on details and the requested manual dialog" do
    destination = @member.create_payout_destination!(wallet: "paypal", identifier: "requester@example.test", confirmed_at: Time.current)
    [ :finance_admin, :platform_admin ].each do |role|
      @admin.roles = [ roles(role) ]
      log_in_as(@admin)
      get admin_reimbursement_requests_path
      assert_select ".requester-account", count: 0
      assert_not_includes response.body, destination.identifier
      [ @expense, @reservation ].each do |request|
        path = edit_admin_reimbursement_request_path(request)
        get path
        assert_account(".admin-expense-details", destination)
        if request.campsite_registration?
          assert_select ".finance-reservation > section:first-child dt", text: "Fees paid", count: 1
          assert_select ".finance-reservation > section:first-child dd", text: "$55.25"
          assert_select ".finance-payment > dl .requester-amount dd", text: "$55.25"
        else
          assert_select "dt", text: "Fees paid", count: 0
        end
        assert_select ".confirmation-row", count: 0
        labels = css_select(".manual-reimbursement-summary dt").map { |label| label.text.strip }
        if request.campsite_registration?
          assert_equal [ "Requested by", "Campsite", "Dates", "Amount", "Recorded by" ], labels
          assert_select ".manual-reimbursement-summary > div:nth-child(2) dd", text: "Hidden Valley"
          assert_equal %w[2026-07-01 2026-07-03], css_select(".manual-reimbursement-summary time").map { |date| date["datetime"] }
          assert_select "dialog .requester-account, dialog .requester-provider, dialog .reimbursement-copy-icon", count: 0
          assert_select "dialog .requester-amount dd", text: "$55.25", count: 1
          assert_select "dialog .manual-reimbursement-summary", text: /#{Regexp.escape(destination.identifier)}/, count: 0
        else
          assert_account(".request-manual-reimbursement dialog", destination, manual: true)
          assert_equal [ "Requested by", "Reimbursement account", "Amount", "Club expense", "Recorded by" ], labels
        end
      end
      destination.update!(wallet: "venmo", identifier: "requester-climber")
    end
  end

  test "the saved account is the current requester's even after a payment or a linked campsite change" do
    log_in_as(assign_role(@admin, :finance_admin))
    destination = @member.create_payout_destination!(wallet: "venmo", identifier: "old-handle", confirmed_at: Time.current)
    @expense.create_campsite_reimbursement!.attempts.create!(source: "paypal", method: "venmo", status: "succeeded",
      amount_cents: 1405, expense_date: @expense.expense_date, expense_description: @expense.description,
      destination_identifier: destination.identifier, completed_at: Time.current)
    destination.update!(identifier: "415-555-0123", venmo_recipient_type: "PHONE")
    get edit_admin_reimbursement_request_path(@expense)
    assert_account(".admin-expense-details", destination, actionable: false)
    assert_select ".requester-account small", text: /may have been different/
    assert_not_includes response.body, "old-handle"
    assert_select ".request-manual-reimbursement", count: 0
    @reservation.update!(campsite: campsites(:yosemite_a))
    @reservation.campsite.update!(registered_by: @admin)
    get edit_admin_reimbursement_request_path(@reservation)
    assert_account(".admin-expense-details", destination, actionable: false)
    assert_select ".request-manual-reimbursement", count: 0
  end

  test "closed, unconfirmed campsite and in-flight requests do not invite payment" do
    log_in_as(assign_role(@admin, :finance_admin))
    destination = @member.create_payout_destination!(wallet: "paypal", identifier: "unpaid@example.test", confirmed_at: Time.current)
    @reservation.update!(field_confirmations: {})
    get edit_admin_reimbursement_request_path(@reservation)
    assert_account(".admin-expense-details", destination, actionable: false)
    assert_select ".confirmation-row", count: 0
    %w[denied withdrawn].each do |state|
      @expense.update!(status: state, denial_reason: ("Duplicate" if state == "denied"))
      get edit_admin_reimbursement_request_path(@expense)
      assert_account(".admin-expense-details", destination, actionable: false)
    end
    @expense.pending!
    @expense.create_campsite_reimbursement!.attempts.create!(source: "paypal", method: "paypal", status: "processing",
      amount_cents: 1405, expense_date: @expense.expense_date, expense_description: @expense.description)
    get edit_admin_reimbursement_request_path(@expense)
    assert_account(".admin-expense-details", destination, actionable: false)
    assert_select ".request-manual-reimbursement, .reimbursement-shortcuts", count: 0
  end

  test "a missing account does not block manual recording or offer a copy action" do
    log_in_as(assign_role(@admin, :finance_admin))
    [ @expense, @reservation ].each do |record|
      get edit_admin_reimbursement_request_path(record)
      assert_select ".requester-account dd", text: "No reimbursement account set up.", count: record.club_expense? ? 2 : 1
      assert_select ".requester-account button, .reimbursement-copy-icon, .reimbursement-shortcuts", count: 0
      assert_select "button", text: "Record manual reimbursement"
      assert_not_includes response.body, "admin-only"
    end
  end

  test "only a saved Venmo handle offers a prefill and the payment URL is not embedded on a club expense" do
    log_in_as(assign_role(@admin, :finance_admin))
    destination = @member.create_payout_destination!(wallet: "venmo", identifier: "test-climber", confirmed_at: Time.current)
    destination.update_column(:identifier, "@test-climber") # Legacy handle
    get edit_admin_reimbursement_request_path(@expense)
    assert_select ".requester-account .payout-destination-value", text: "@test-climber", count: 2
    assert_not_includes response.body, "account.venmo.com"
    assert_select "button[data-action='reimbursement-copy#openVenmo']", count: 1
    assert_not_includes response.body, "recipients="

    destination.update_column(:identifier, "invalid&amount=1")
    assert_legacy_venmo_control("Venmo")
    { "EMAIL" => "requester@example.test", "PHONE" => "+14155550123" }.each do |type, value|
      destination.update!(venmo_recipient_type: type, identifier: value)
      assert_legacy_venmo_control("Venmo · #{PayoutDestination::RECIPIENT_TYPES.fetch('venmo').fetch(type)}")
    end
  end

  test "the details page requires finance access" do
    @member.create_payout_destination!(wallet: "paypal", identifier: "requester@example.test", confirmed_at: Time.current)
    path = edit_admin_reimbursement_request_path(@expense)
    get path
    assert_redirected_to new_session_path
    log_in_as(assign_role(@admin, :trip_admin))
    get path
    assert_redirected_to root_path
    assert_not_includes response.body, "requester@example.test"
  end

  private

  def assert_venmo_guidance(prefill:)
    paragraphs = []
    paragraphs << "This opens a Venmo payment link with pre-filled recipient and amount." if prefill
    paragraphs << "This won’t automatically pay. Confirm details on Venmo before pressing pay."
    paragraphs << "Make sure you are already logged into Venmo."
    assert_select "dialog .venmo-payment-action, dialog [role=tooltip], dialog [data-action='reimbursement-copy#openVenmo']", count: 0
    assert_select ".venmo-payment-action [role=tooltip]", count: 1 do |tooltips|
      tooltips.each do |tooltip|
        assert_equal paragraphs, tooltip.css("span").map(&:text)
        assert_equal paragraphs.size - 1, tooltip.css("span + br + br + span").size
      end
    end
    assert_not_includes response.body, "Verify the recipient and amount in Venmo before paying."
  end

  def assert_legacy_venmo_control(label)
    get edit_admin_reimbursement_request_path(@expense)
    assert_response :success
    assert_select ".venmo-payment-action button", text: "Open Venmo and pay", count: 1
    assert_venmo_guidance(prefill: false)
    assert_select "dialog .requester-account strong", text: label
    assert_select "[data-reimbursement-copy-target=description]", text: "Cragmont Climbing: Dinner supplies", count: 1
    assert_select "dialog button[aria-label='Copy recipient']"
    assert_select "dialog button[aria-label='Copy amount']", count: 0
  end

  def assert_account(scope, destination, actionable: true, manual: false)
    assert_response :success
    assert_includes response.headers["Cache-Control"], "no-store"
    assert_not_includes response.body, "admin-only"
    assert_select "#{scope} #{manual ? '.manual-reimbursement-summary' : '.finance-payment > dl'}" do
      if manual
        assert_select ".requester-account dt.visually-hidden", text: "Reimbursement account"
        assert_select ".requester-account dt:not(.visually-hidden)", count: 0
      else
        assert_select "dt", text: "Reimbursement account", count: 0
        assert_select ".requester-provider dt", text: "Provider"
        assert_select ".requester-provider .requester-wallet", text: PayoutDestination::WALLETS.fetch(destination.wallet)
        assert_select ".requester-provider + .requester-account dt", text: { "USER_HANDLE" => "Handle", "EMAIL" => "Email", "PHONE" => "Phone" }.fetch(destination.recipient_type)
      end
      assert_select (manual ? "strong" : ".requester-wallet"), text: /#{PayoutDestination::WALLETS.fetch(destination.wallet)}/
      assert_select ".payout-destination-value", text: destination.display_identifier
      assert_select "input, .warning-status", count: 0
      if actionable
        (manual ? %w[recipient] : %w[recipient amount]).each do |value|
          assert_select "[data-reimbursement-copy-target=#{value}]"
          assert_select "button[type=button][aria-label='Copy #{value}'][title='Copy #{value}']", text: "", count: 1 do
            assert_select "svg[aria-hidden=true]"
          end
        end
        if destination.wallet == "paypal"
          assert_select ".requester-note, [aria-label='Copy note']", count: 0
          unless manual
            assert_select ".paypal-payment-action [role=tooltip] span", count: 2
            assert_select ".paypal-payment-action [role=tooltip]", text: /pre-filled/, count: 0
          end
          assert_select "a[href=?][target=_blank][rel~=noopener][rel~=noreferrer][referrerpolicy=no-referrer][data-turbo=false][data-turbo-prefetch=false]",
            "https://www.paypal.com/", text: "Open PayPal"
        elsif manual
          assert_select ".venmo-payment-action, [role=tooltip]", count: 0
          assert_select "[role=status][data-reimbursement-copy-target=feedback]"
        else
          assert_select ".venmo-payment-action button.button:not(.secondary)", text: "Open Venmo and pay"
        end
        prefill = destination.wallet == "venmo" && destination.recipient_type == "USER_HANDLE"
        if prefill
          assert_select (manual ? "strong" : ".requester-wallet"), text: "Venmo"
        end
        assert_select "button[data-action='reimbursement-copy#openVenmo']", count: prefill && !manual ? 1 : 0
        assert_not_includes response.body, "Venmo note"
        if manual
          assert_select ".requester-amount dd", text: "$14.05"
          assert_select "[data-reimbursement-copy-target=amount], [aria-label='Copy amount']", count: 0
        else
          assert_select "[data-reimbursement-copy-target=amount]", text: /\A(14\.05|55\.25)\z/
        end
      else
        assert_select "button, a, .reimbursement-shortcuts", count: 0
      end
    end
    assert_not css_select("*").any? { |node| node.values.any? { |value| value.include?(destination.identifier) } }
  end
end

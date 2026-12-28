require "test_helper"

class Admin::RequesterAccountTest < ActionView::TestCase
  include UiHelper

  test "an unconfirmed account is explicitly marked for verification" do
    requester = users(:sam)
    @payment_destination = requester.build_payout_destination(wallet: "venmo", identifier: "test-climber")
    @display_amount = "$25.00"
    render partial: "admin/reimbursement_requests/requester_account", locals: { submission: ReimbursementRequest.new(user: requester) }
    assert_select ".requester-account .warning-status", text: "Unconfirmed"
    assert_select ".requester-account small", text: /Verify this account/
    assert_select ".payout-destination-value", text: "@test-climber"
    assert_select ".reimbursement-shortcuts", count: 0
  end
end

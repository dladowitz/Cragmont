# Campsite reimbursements

The person listed under **Registered by** can confirm a reimbursement account in Profile regardless of club membership. Venmo accepts a handle without the `@` symbol, an account email address, or a US mobile number. PayPal accepts an account email address, phone number, or account ID. A Finance Admin or Super Admin reviews and sends the recorded fee from **Finances → Campsite Reimbursements**. Use **Record Reimbursement** after an external payment and enter its confirmation number if available.

## PayPal account and application setup

1. Ask the club bank which legal name and tax ID are on the account. Ask PayPal which Business account type and verification documents it accepts for the club's legal structure. If bank and club records confirm there is no existing EIN, an authorized club representative can obtain one from the IRS when applicable. Use the club's organizational details and supply the representative's personal details in the separate verification fields.
2. Verify the Business account, link the club bank, and request **Payouts** access under **Pay & Get Paid → Payouts**. Describe recurring reimbursements to people who purchased campsite reservations on the club's behalf. Confirm both Venmo and PayPal are available for that use. [PayPal Payouts application instructions](https://www.paypal.com/us/cshelp/article/what-is-the-payouts-api-formerly-known-as-mass-pay-and-how-to-apply-for-it-help250)
3. Use separate PayPal REST apps and sandbox sender and recipient accounts. Register each environment's HTTPS endpoint at `/paypal/webhooks` and subscribe to the [payout batch and item events](https://developer.paypal.com/payouts/webhooks/). Copy the webhook ID for the REST app that creates payouts.

## Configuration and pilot

Set `PAYPAL_CLIENT_ID`, `PAYPAL_CLIENT_SECRET`, and `PAYPAL_WEBHOOK_ID` in the environment's secret configuration. Set `PAYPAL_ENVIRONMENT=sandbox` on staging and `PAYPAL_ENVIRONMENT=live` on production. Live endpoints work only in Rails production. Staging needs isolated data and sandbox credentials. Automated sends require `PAYPAL_PAYOUTS_ENABLED=true`. Leave it unset until ready to test.

- Ensure Solid Queue is running, including the 15-minute reconciliation task. Use a Sandbox PayPal email to validate payouts, status updates, signed webhooks, failures and returns. Cragmont allows Sandbox attempts for Venmo and PayPal phone destinations and shows a warning before sending. PayPal documents `PHONE` as unsupported in Sandbox under the payout item's `recipient_type`. [PayPal Payouts request reference](https://developer.paypal.com/api/payments.payouts-batch/v1/definitions/create_payout_request/#:~:text=The%20PayPal%20sandbox%20does%20not%20support%20the%20PHONE%20recipient%20type)
- Apply the additive migration with automation disabled. Check that the counts and totals of legacy completed campsite records match the backfilled manual attempts. Keep the legacy columns for this release. The migration is intentionally irreversible because the tables hold financial history.
- After PayPal approves live access, fund the PayPal balance from the club bank to cover the reimbursement and fees. Confirm the recipient consents and enable the production flag for one small, authorized reimbursement. Compare the transaction ID, amount, fee, recipient, and status with PayPal's activity report before routine sends. [PayPal funding and pricing](https://www.paypal.com/us/business/make-payments/mass-payments)
- Keep the same production Rails secret key base while stored payout identifiers must remain readable. Plan a data re-encryption before rotating it.

## Handling payout exceptions

- Finance can cancel a queued reimbursement until submission starts and then record a manual payment. Setting `PAYPAL_PAYOUTS_ENABLED=false` pauses submissions and keeps status reconciliation running with configured credentials.
- Resolve insufficient balance before creating another attempt, or record a manual payment after confirming the previous attempt failed. The history shows the sender batch ID, PayPal batch and item IDs, and any debug ID. An unclaimed or held payout can still succeed. Verify that cancellation, return, or failure is final before sending again.
- An ambiguous submission keeps the reimbursement locked. The worker reuses the same request identifiers for up to 24 hours, and a signed webhook can still recover the outcome. If it stays unresolved, ask PayPal support to look up the sender batch ID. An operator can run `PaypalPayoutSyncJob.perform_now(batch_id: "PAYPAL_BATCH_ID")` in Rails with the confirmed PayPal batch ID to reconcile against the API. Keep the same PayPal account and REST app while payouts remain open.
- Keep automated payouts disabled if the club cannot get approval. If rolling back application code after payouts were recorded, take reimbursement actions offline until the ledger-aware release is restored. Older code reads the legacy campsite columns.

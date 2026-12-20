# Campsite reimbursements

The person listed under **Registered by** can confirm a reimbursement account in **Reimbursements** regardless of club membership. Venmo accepts a handle without the `@` symbol, an account email address, or a US mobile number. Use a PayPal email address or phone number for new PayPal payouts. A Finance Admin or Super Admin reviews and sends the recorded fee from **Finances → Campsite Reimbursements**. Use **Record Reimbursement** after an external payment and enter its confirmation number if available.

## Review a member request

In **Finances → Reimbursement Requests**, choose **Confirm Campsite Details**. Switch between the receipt images to verify the reservation and fees. If no receipt is attached, verify the details with the requester. Leave disputed fields unchecked.

Edit any incorrect reservation details. The location comes from the selected campground. The requester stays tied to the account that submitted the request. Once the campsite is added to a trip, the request and its confirmations are read-only. Use **Edit Campsite** on the trip to make changes. The request retains the details confirmed when it was added.

Check each field as you verify it. Editing a field keeps its checkmark unless you uncheck it. Choose **Save** to record corrections and confirmations together, or **Cancel** to discard both. Both actions return you to the request list. If an optional field is blank, confirm that the omission is appropriate.

All seven fields must be confirmed before adding the campsite, sending a payout, or recording an external reimbursement. Confirming fields does not send money or change the request status.

After saving all seven confirmations, choose **Review & Send Reimbursement** on the request list. A trip is optional. Verify the recipient, destination, and amount before selecting **Send**. The request stays pending and read-only while the payout is in progress. Open **Reimbursement Details** to check its status.

On a paid request, use **Edit Campsite Details** to correct the reservation or fees before adding it to a trip. Corrections leave the original payment amount and history unchanged.

You can use **Add to trip** before or after payment. The payment history follows the campsite onto the trip, so a completed payout stays paid. Deleting a campsite with no active signups returns its payment history to the original request. The paid request becomes editable again and can be added to another trip without sending a second payment.

To deny an editable pending request, select **Deny Reimbursement** on **Confirm Campsite Details**, enter the reason, and choose **Confirm Denial**. **The requester will see the exact reason you enter.** Leave out names, private information, and internal notes. This closes the request without saving any other edits. In the **Denied** or **All** list, select **Show Denial Reason** on the request row to read the reason.

## PayPal account and application setup

1. Ask the club bank which legal name and tax ID are on the account. Ask PayPal which Business account type and verification documents it accepts for the club's legal structure. If bank and club records confirm there is no existing EIN, an authorized club representative can obtain one from the IRS when applicable. Use the club's organizational details and supply the representative's personal details in the separate verification fields.
2. Verify the Business account, link the club bank, and request **Payouts** access under **Pay & Get Paid → Payouts**. Describe recurring reimbursements to people who purchased campsite reservations on the club's behalf. Confirm both Venmo and PayPal are available for that use. [PayPal Payouts application instructions](https://www.paypal.com/us/cshelp/article/what-is-the-payouts-api-formerly-known-as-mass-pay-and-how-to-apply-for-it-help250)
3. Use separate PayPal REST apps and sandbox sender and recipient accounts. Register each environment's HTTPS endpoint at `/paypal/webhooks` and subscribe to the [payout batch and item events](https://developer.paypal.com/payouts/webhooks/). Copy the webhook ID for the REST app that creates payouts.

## Test PayPal payouts in development

1. Use a dedicated PayPal Sandbox REST app and separate [sandbox accounts](https://developer.paypal.com/tools/sandbox/accounts/) for the business sender and recipient. Use test data locally.
2. Start Rails and run `bin/enable-paypal` in another terminal. For Rails on port 3001, run `bin/enable-paypal 3001`. The script checks the server and starts ngrok with a built-in local relay. The relay forwards only `POST /paypal/webhooks` and rewrites the host for Rails. The forwarding port shown by ngrok belongs to the relay and will differ from the Rails port. Keep it running throughout the test.
3. **Check the webhook for each new ngrok session.** Open the payout app in the [PayPal Developer Dashboard](https://developer.paypal.com/dashboard/applications/sandbox) under **Sandbox**. Compare the saved webhook URL with the current ngrok HTTPS forwarding URL followed by `/paypal/webhooks`. If they differ, edit the existing webhook and save `https://<current-ngrok-host>/paypal/webhooks` before sending a test payout.
   - On first setup, [add a webhook](https://developer.paypal.com/api/rest/webhooks/) at that URL, subscribe to the [payout batch and item events](https://developer.paypal.com/payouts/webhooks/), and copy the webhook ID.
4. Set the following values in `.env.development` at the root of the main Cragmont checkout. Use the checkout’s ignored `.env.development.local` for worktree-specific overrides. Replace the placeholders with values from that same Sandbox app. Restart Rails on the chosen port after changes.

   ```dotenv
   PAYPAL_ENVIRONMENT=sandbox
   PAYPAL_CLIENT_ID=<sandbox-client-id>
   PAYPAL_CLIENT_SECRET=<sandbox-client-secret>
   PAYPAL_WEBHOOK_ID=<sandbox-webhook-id>
   PAYPAL_PAYOUTS_ENABLED=true
   ```

5. In Cragmont, have the test user confirm the recipient’s Sandbox PayPal email under **Reimbursements → Manage reimbursement account**. On a test campsite, set **Registered by** to that user and enter a small positive registration fee.
6. As a Finance Admin or Super Admin, open **Finances → Campsite Reimbursements → Review & Send Reimbursement**. Check the recipient and amount, then send once. Look for `POST /paypal/webhooks` with HTTP 200 in the Rails log. Refresh the reimbursement history and compare the result with the Sandbox account activity. A queued payout alone does not confirm payment.
7. After the test completes, press Ctrl+C to stop ngrok, set `PAYPAL_PAYOUTS_ENABLED=false`, and restart Rails.

If events are missing, check the Rails port printed by the script and the public URL first. If the hostname changes, update the PayPal Sandbox webhook URL. If you recreate the webhook, replace `PAYPAL_WEBHOOK_ID` too. Restart Rails after environment changes. If Rails blocks the host, check that you started ngrok through `bin/enable-paypal`. For HTTP 400, check the webhook ID and Sandbox app credentials before retrying delivery.

## Configuration and pilot

Set `PAYPAL_CLIENT_ID`, `PAYPAL_CLIENT_SECRET`, and `PAYPAL_WEBHOOK_ID` in the environment's secret configuration. Set `PAYPAL_ENVIRONMENT=sandbox` on staging and `PAYPAL_ENVIRONMENT=live` on production. Live endpoints work only in Rails production. Staging needs isolated data and sandbox credentials. Automated sends require `PAYPAL_PAYOUTS_ENABLED=true`. Leave it unset until ready to test.

- Ensure Solid Queue is running, including the payout reconciliation task (every 15 minutes by default, adjustable under Backend → Jobs). Use a Sandbox PayPal email to validate payouts, status updates, signed webhooks, failures and returns. Cragmont allows Sandbox attempts for Venmo and PayPal phone destinations and shows a warning before sending. PayPal documents `PHONE` as unsupported in Sandbox under the payout item's `recipient_type`. [PayPal Payouts request reference](https://developer.paypal.com/api/payments.payouts-batch/v1/definitions/create_payout_request/#:~:text=The%20PayPal%20sandbox%20does%20not%20support%20the%20PHONE%20recipient%20type)
- Apply the additive migration with automation disabled. Check that the counts and totals of legacy completed campsite records match the backfilled manual attempts. Keep the legacy columns for this release. The migration is intentionally irreversible because the tables hold financial history.
- After PayPal approves live access, fund the PayPal balance from the club bank to cover the reimbursement and fees. Confirm the recipient consents and enable the production flag for one small, authorized reimbursement. Compare the transaction ID, amount, fee, recipient, and status with PayPal's activity report before routine sends. [PayPal funding and pricing](https://www.paypal.com/us/business/make-payments/mass-payments)
- Keep the same production Rails secret key base while stored payout identifiers must remain readable. Plan a data re-encryption before rotating it.

## Handling payout exceptions

- Finance can cancel a queued reimbursement until submission starts and then record a manual payment. Setting `PAYPAL_PAYOUTS_ENABLED=false` or leaving it unset pauses automated submissions, recurring payout status checks and periodic retries of undelivered notices. Restart Rails and Solid Queue after changing the flag. The saved Jobs preference and interval are preserved. Monitor pending payouts directly with PayPal while paused. Webhooks and individual sync jobs can still update status. Manual reimbursement recording remains available.
- Resolve insufficient balance before creating another attempt, or record a manual payment after confirming the previous attempt failed. The history shows the sender batch ID, PayPal batch and item IDs, and any debug ID. An unclaimed or held payout can still succeed. Verify that cancellation, return, or failure is final before sending again.
- An ambiguous submission keeps the reimbursement locked. The worker reuses the same request identifiers for up to 24 hours, and a signed webhook can still recover the outcome. If it stays unresolved, ask PayPal support to look up the sender batch ID. An operator can run `PaypalPayoutSyncJob.perform_now(batch_id: "PAYPAL_BATCH_ID")` in Rails with the confirmed PayPal batch ID to reconcile against the API. Keep the same PayPal account and REST app while payouts remain open.
- Keep automated payouts disabled if the club cannot get approval. If rolling back application code after payouts were recorded, take reimbursement actions offline until the ledger-aware release is restored. Older code reads the legacy campsite columns.

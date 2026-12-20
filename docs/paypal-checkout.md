# Campsite checkout

New paid campsite signups use Stripe by default. A super admin can change the club default under **Admin → Finances → Payment Settings**. Super admins and finance admins can choose **Use club default**, **Stripe** or **PayPal** on each admin user page. The primary participant's choice covers the whole party. The payment provider change history records the admin ID, optional participant ID, previous choice, new choice and time. A blank user ID means a club-wide change.

Only new payments use these settings. Existing links, renewals and refunds stay with the original processor. Manual payments, waived fees, separate emailed payment requests and outgoing reimbursements are independent.

## Payment choices

When selecting PayPal, choose **Standard cards** for the guest card form or **Advanced cards** for embedded card fields. Check **Allow PayPal wallet** to add a PayPal button alongside either choice. PayPal controls funding options on its own site. Older wallet-only settings continue to work until edited.

**Allow Venmo** is off by default and works independently of the PayPal wallet with either card type. The [Venmo SDK component](https://developer.paypal.com/venmo/) checks eligibility before showing its button. This requires a US business account and an eligible US buyer paying in USD. Verify eligibility for the live merchant before rollout. Test cancellation, approval, capture and refund with an eligible sandbox session. Incoming Venmo payments use the same PayPal order and capture records as card payments. This setting does not affect Venmo reimbursements.

Select **Use club default** on a participant’s profile to inherit the club provider, card type and wallet setting. Each new payment stores the card type and both optional payment settings so later changes to admin settings do not affect that order. The [PayPal JavaScript SDK v6](https://developer.paypal.com/sdk/js/reference) collects card details in hosted fields. The server verifies the order, amount and capture status with PayPal and accepts a wallet approval on an Advanced Cards order only when the order allows it.

Advanced Cards requires `PAYPAL_ADVANCED_CARDS_ENABLED=true` and PayPal eligibility. Leave the flag off in production until PayPal approves the live app. If cards are unavailable, participants can still use the wallet when enabled. Before disabling Advanced Cards, switch new signups to another method and check for pending orders.

In Sandbox, test the card fields with a [PayPal test card](https://developer.paypal.com/platforms/checkout/save-payment-methods/during-purchase/js-sdk/cards/#test-cards). Verify the order has a card payment source, the fee matches the capture and only one payment is recorded if the webhook arrives first. Verify canceling card verification allows another attempt. Check the wallet link separately. Sandbox fees are simulated and may differ from live fees.

## Sandbox and staging

1. Run migrations. Use the environment's PayPal REST app with Checkout enabled. Set `PAYPAL_ENVIRONMENT=sandbox`, `PAYPAL_CLIENT_ID`, `PAYPAL_CLIENT_SECRET` and `PAYPAL_WEBHOOK_ID` as described in [PayPal setup](campsite-payouts.md). Keep credentials out of Git. The checkout and payout clients share this app and webhook. Keep the payout event subscriptions.
2. Add checkout events to the existing HTTPS `/paypal/webhooks` endpoint. Subscribe to `CHECKOUT.ORDER.APPROVED`, `CHECKOUT.ORDER.COMPLETED`, `PAYMENT.CAPTURE.DECLINED`, `PAYMENT.CAPTURE.COMPLETED`, `PAYMENT.CAPTURE.PENDING`, `PAYMENT.CAPTURE.DENIED`, `PAYMENT.CAPTURE.REFUNDED`, `PAYMENT.REFUND.PENDING`, `PAYMENT.REFUND.COMPLETED`, `PAYMENT.REFUND.CANCELLED`, `PAYMENT.REFUND.DENIED` and `PAYMENT.REFUND.FAILED` where available. For development, use `bin/enable-paypal` to forward the webhook. The buyer returns directly to the Rails site.
3. Set `PAYPAL_CHECKOUT_ENABLED=true` and restart Rails. Keep the default Stripe. Assign PayPal to one test participant. Confirm the settings panel shows PayPal Sandbox. Test with a separate sandbox buyer. Try cancel and resume, complete a paid signup with a guest, verify the transaction, fee and capacity, then issue partial and remaining refunds. Confirm another participant still gets Stripe Checkout. Test an expired hold and a waitlist confirmation.
4. Check the Solid Queue worker and recurring scheduler in staging. With `PAYPAL_CHECKOUT_ENABLED=true`, staging and production check Finance settings every 150 seconds. Solid Queue enqueues reconciliation only if the club default is PayPal or at least one user has an explicit PayPal assignment. Workers recheck both conditions before processing orders and refunds. Finance changes take effect without a restart. In development run `bin/rails runner 'PaypalCheckoutReconciliationJob.perform_now'` with a running job adapter, or use `bin/rails console` and wait for the jobs to finish. Keep credentials for the same merchant and environment while payments remain open.

## Live rollout and rollback

Leave `PAYPAL_CHECKOUT_ENABLED` unset or false in production during review. Stripe handles all new checkouts in that state. Existing overrides remain saved. Verify sandbox capture and refunds, confirm PayPal has cleared live checkout, and verify the live credentials, webhook subscriptions and scheduler before enabling. Production only uses `PAYPAL_ENVIRONMENT=live`. Review saved overrides and keep the club default Stripe for the initial pilot. Verify a real payment and its refund with authorized participants before expanding.

To return **all new payments** to Stripe, set `PAYPAL_CHECKOUT_ENABLED=false`. Changing just the club default preserves explicit overrides. Restart Rails, workers and the scheduler after changing the flag. When the flag is false or unset, the scheduler omits checkout reconciliation and queued reconciliation runs exit immediately. Payout reconciliation is independent.

Review pending PayPal orders and refunds before switching off checkout or removing the last PayPal selection in Finance. Without the periodic sweep, abandoned orders may keep spots on hold and pending refunds may need manual follow-up. Keep webhooks, API credentials and workers available for existing transactions. Individual sync and refund jobs still run, including jobs already queued. Monitor unresolved records and use the individual retry steps below.

## Reconciliation

Use the saved order ID, capture ID and refund ID to compare activity with PayPal. Approval alone does not confirm a spot. A pending or uncertain capture keeps the signup on hold. Never create another charge to resolve an unknown result. Review unresolved captures or refunds with PayPal before taking manual action. Reconciliation stops repeating uncertain submission requests after five hours and continues checking known provider IDs. Use `PaypalCheckoutSyncJob.perform_now(payment_id)` or `PaypalRefundJob.perform_now(refund_id)` to retry reconciliation. A refund without a provider ID after the retry window requires manual verification using the saved request UUID and capture ID. Issue refunds through Cragmont so the ledger has a matching refund record.

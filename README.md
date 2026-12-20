### Cragmont Climbing Club

For new pages and UI changes, see the [design language and UX decisions](docs/design-language.md).
For report editing, automatic album publication, the session API, and migrations, see [trip reports](docs/trip-reports.md).
For PayPal setup and the finance workflow, see [campsite reimbursements](docs/campsite-payouts.md).
For incoming campsite payments, see [Stripe and PayPal checkout](docs/paypal-checkout.md).



### Running Development

#### Shared development settings

Keep development credentials in `.env.development` at the root of the main Cragmont checkout. Git ignores this file, so it stays in place when you switch branches. Set its permissions with `chmod 600 .env.development`. Never commit credentials.

On this Mac, a local Git `post-checkout` hook links new worktrees to the main checkout’s `.env.development` if the path is absent and Git ignores it. Edit the main file to update all linked worktrees. A separate clone needs its own setup.

Shell variables take precedence, followed by `.env.development.local`, `.env.local`, `.env.development`, and `.env`. Use `.env.development.local` for a worktree-specific override such as a tunnel hostname. Restart Rails after changes.

Worktrees sharing a development database should also share `DEVELOPMENT_PAYOUT_KEY_HEX` in `.env.development`. For a fresh database, generate it once with `openssl rand -hex 32`. For existing payouts, use the hex-encoded payout key from the checkout that can read them. Each checkout can also read its own older records. Keep the original checkout’s `tmp/local_secret.txt` until you verify access.

#### Stripe webhooks

In the terminal
`> stripe listen --forward-to localhost:3000/stripe/webhooks`
`Your webhook signing secret is whsec_XXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXX`

Update `STRIPE_WEBHOOK_SECRET` in `.env.development`
`STRIPE_WEBHOOK_SECRET=whsec_XXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXX`


Start Rails Server in the terminal
`> rails s`

#### Testing PayPal in development

Start Rails, then open a separate terminal at the **root of the Cragmont repository** and run `bin/enable-paypal`. The script checks Rails at `/up`, runs a local relay for `POST /paypal/webhooks` only, and starts [ngrok](https://ngrok.com/docs/gateway/endpoints/http) without paid traffic policies. The relay picks a temporary port automatically and stops with ngrok. It uses `PORT` or defaults to 3000. An explicit port takes precedence. Stop any previous ngrok session first.

| Rails | PayPal Sandbox tunnel |
| --- | --- |
| `bin/rails server -p 3001` | `bin/enable-paypal 3001` |

**Update the PayPal Sandbox webhook every time you start a new ngrok session.** Open the Sandbox app in the [PayPal Developer Dashboard](https://developer.paypal.com/dashboard/applications/sandbox). The forwarding URL will have changed, so edit the existing webhook to match `https://<current-ngrok-host>/paypal/webhooks`.

For example, [https://0560-73-252-174-203.ngrok-free.app/paypal/webhooks](https://0560-73-252-174-203.ngrok-free.app/paypal/webhooks)

Save the URL printed by `bin/enable-paypal` for your current session before testing.

Follow the [local payout test guide](docs/campsite-payouts.md#test-paypal-payouts-in-development) for credentials and verification. Press Ctrl+C to stop the tunnel.

### Staging
Staging is at https://staging.cragmontclimbing.com/
It's on an instance that goes to sleep. Will need 30-60 seconds to wake up. 

### Calendar subscriptions

The Trips page embeds the same public Google Calendar used by the original Cragmont site. Use its public iCal feed URL to subscribe in Apple Calendar or another calendar app; existing Google Calendar subscribers do not need to resubscribe.

Existing subscribers to `/trips/calendar.ics` still receive the signup site's separate feed. Calendar apps choose their own refresh interval.

#### Google Calendar sync

When enabled, Solid Queue reconciles current published and archived trips to Google Calendar every five minutes by default. Super Admins and Technical Admins can change the interval under Backend → Jobs. It updates or removes only events it created, skips matching manual events, and does not edit historical club events. It exports only the public trip title, location, dates, and signup page URL, without attendees or notifications.

Set `CLUB_CALENDAR_CLIENT_ID`, `CLUB_CALENDAR_CLIENT_SECRET`, and `CLUB_CALENDAR_REFRESH_TOKEN` as secret Heroku config vars. Use an OAuth refresh token with scope `https://www.googleapis.com/auth/calendar.events` for an account with permission to edit the target calendar. Enable the Calendar API for that OAuth project. Ensure Solid Queue is running (for the single-process setup, `SOLID_QUEUE_IN_PUMA` must be set). Do not commit or paste credentials into chat.

Production targets the original club calendar. To test end to end on staging, set `CLUB_CALENDAR_STAGING_ID` to a separate test calendar and use credentials that cannot edit the live club calendar. The staging embed and its iCal link will use the test calendar; staging refuses the production calendar ID. Without credentials, sync is disabled. A one-off `bin/rails runner 'ClubCalendarSyncJob.perform_now'` can verify configuration before waiting for the next scheduled run.

The feed includes published and archived trips, excludes drafts and deleted trips, and omits descriptions and member links. Camping trips cover their full date range. Single-day events with meeting times use America/Los_Angeles (including daylight saving time); events without times are all-day. Trip forms currently have no per-event time zone.

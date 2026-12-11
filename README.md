### Cragmont Climbing Club

For new pages and UI changes, see the [design language and UX decisions](docs/design-language.md).
For report editing, automatic album publication, the session API, and migrations, see [trip reports](docs/trip-reports.md).
For PayPal setup and the finance workflow, see [campsite reimbursements](docs/campsite-payouts.md).



### Running Development
You need to setup a Stripe Webhook

In the terminal
`> stripe listen --forward-to localhost:3000/stripe/webhooks`
`Your webhook signing secret is whsec_XXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXX`

Update the .env.development file
`STRIPE_WEBHOOK_SECRET=whsec_XXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXX`


Start Rails Server in the terminal
`> rails s`

### Staging
Staging is at https://staging.cragmontclimbing.com/
It's on an instance that goes to sleep. Will need 30-60 seconds to wake up. 

### Calendar subscriptions

The Trips page embeds the same public Google Calendar used by the original Cragmont site. Use its public iCal feed URL to subscribe in Apple Calendar or another calendar app; existing Google Calendar subscribers do not need to resubscribe.

Existing subscribers to `/trips/calendar.ics` still receive the signup site's separate feed. Calendar apps choose their own refresh interval.

#### Google Calendar sync

When enabled, Solid Queue reconciles current published and archived trips to Google Calendar every five minutes. It updates or removes only events it created, skips matching manual events, and does not edit historical club events. It exports only the public trip title, location, dates, and signup page URL, without attendees or notifications.

Set `CLUB_CALENDAR_CLIENT_ID`, `CLUB_CALENDAR_CLIENT_SECRET`, and `CLUB_CALENDAR_REFRESH_TOKEN` as secret Heroku config vars. Use an OAuth refresh token with scope `https://www.googleapis.com/auth/calendar.events` for an account with permission to edit the target calendar. Enable the Calendar API for that OAuth project. Ensure Solid Queue is running (for the single-process setup, `SOLID_QUEUE_IN_PUMA` must be set). Do not commit or paste credentials into chat.

Production targets the original club calendar. To test end to end on staging, set `CLUB_CALENDAR_STAGING_ID` to a separate test calendar and use credentials that cannot edit the live club calendar. The staging embed and its iCal link will use the test calendar; staging refuses the production calendar ID. Without credentials, sync is disabled. A one-off `bin/rails runner 'ClubCalendarSyncJob.perform_now'` can verify configuration before waiting for the next scheduled run.

The feed includes published and archived trips, excludes drafts and deleted trips, and omits descriptions and member links. Camping trips cover their full date range. Single-day events with meeting times use America/Los_Angeles (including daylight saving time); events without times are all-day. Trip forms currently have no per-event time zone.

### Cragmont Climbing Club

For new pages and UI changes, see the [design language and UX decisions](docs/design-language.md).
For report editing, automatic album publication, the session API, and migrations, see [trip reports](docs/trip-reports.md).



### Running Development
You need to setup a Stripe Webhook

In the terminal
`> stripe listen --forward-to localhost:3000/stripe/webhooks`
`Your webhook signing secret is whsec_XXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXX`

Update the .env.development file
`STRIPE_WEBHOOK_SECRET=whsec_XXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXX`


Start Rails Server in the terminal
`> rails s`

### Calendar subscriptions

The Trips page embeds the same public Google Calendar used by the original Cragmont site. Use its public iCal feed URL to subscribe in Apple Calendar or another calendar app; existing Google Calendar subscribers do not need to resubscribe. The Google Calendar is maintained separately from trip signup records.

Existing subscribers to `/trips/calendar.ics` still receive the signup site's separate feed. Calendar apps choose their own refresh interval.

The feed includes published and archived trips, excludes drafts and deleted trips, and omits descriptions and member links. Camping trips cover their full date range. Single-day events with meeting times use America/Los_Angeles (including daylight saving time); events without times are all-day. Trip forms currently have no per-event time zone.

# Admin analytics

Super Admins, Site Admins and trip admins can open **Analytics** or follow **Trip interest** from a trip. Both use the last 7, 30, or 90 days or six or nine months through yesterday and compare with the same number of preceding days.

## Configuration

Enable the Google Analytics Data API in the service account's Cloud project. Grant the service account Viewer access to the individual GA4 property. Set these variables in the server environment and restart Rails.

- `GOOGLE_ANALYTICS_PROPERTY_ID` holds the numeric property ID. The existing measurement ID controls the browser tag separately.
- `GOOGLE_ANALYTICS_KEY_FILE` points to a private service account JSON file outside the repository. In development, put the path in the ignored `.env.development.local` file.
- `GOOGLE_ANALYTICS_KEY_JSON` takes precedence over the file path for hosted environments. Supply the complete JSON through the host's secret configuration. Keep it out of source control and logs.

Run `rbenv exec ruby bin/rails runner 'puts Analytics::Dashboard.new(days: 7).available?'` to check connectivity. A 403 in the Rails log can indicate missing property permissions or a disabled API. Successful reports are cached for one hour. Failed requests leave the local counts available.

## Counting rules

- The selected dates use Pacific time. GA4 applies its property time zone to the same date labels. Use Pacific time on the property for aligned day boundaries.
- Visitors are GA4 total users. The site report excludes admin paths. Trip reports match the public trip detail path only. A visitor can appear on multiple days or trips.
- Traffic sources, devices, operating systems and browsers show session shares. Small categories are grouped under Other when more than five categories appear.
- Signup counts include guest records, exclude deleted trips, and group records by creation date and current status. Changes in status can affect past periods. These totals do not attribute a signup to a particular visitor or device.

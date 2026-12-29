# Cragmont InstructionsØ
- For names in example text, default values, placeholders, how-to articles, and screenshots, always use historical Cragmont members Jules Eichorn, Dick Leonard, or Bestor Robinson.
- Use "participant" for people signed up for trips; reserve "signup" for the registration record or action.
- Use fun rock climbing terminology for the site. For example when someone successfully does something say something like "On belay! You've successfully signed up". When they get an error you might say "Wow that was a whipper. You've exceeded the signup limit. 
In general make the verbage fun and engaging for rock climbers. 



## Coding and Infrastructure Conventions
- Display timestamps in Pacific time (America/Los_Angeles) with a 12-hour clock, AM/PM, and the correct PST or PDT label for the date. On Signed waivers, state the time zone once beside the counts and omit it from individual rows. Use PacificTime in Ruby and the shared Pacific time formatter in JavaScript. Convert timestamps before extracting a display date. Leave calendar dates and trip wall-clock times intact, and preserve machine formats for storage, APIs, calendar feeds, and backups.
- Always store uploaded images through Rails Active Storage using Bucketeer in production and staging. Use local disk in development and tests. Never store image bytes or Base64-encoded images in PostgreSQL, even temporarily. Store only image references and metadata there.
- For page or UI work, read `docs/design-language.md` first and use its first-pass and responsive checks.
- Whenever you create or edit a public or admin page, check its visible title for an icon. Keep an appropriate existing icon. If one is missing, choose or design a meaningful icon for that page and place it to the left of the title. Use the shared responsive `.page-title-with-icon` layout and size, with a decorative rounded-outline SVG hidden from screen readers. Scale public title icons with the heading font size (normally 1em). Check desktop and mobile alignment and preserve the existing title size and spacing.
- Use vertical space efficiently. Keep headings, descriptions, and related controls close together. Reserve larger gaps for distinct sections, and preserve readable line spacing and comfortable tap targets.
- Prefer HAML for Rails views.
- Never use native browser confirmation prompts, including `window.confirm`, `data-turbo-confirm`, or framework defaults that invoke them. Always use a well-designed, accessible in-app modal matching the site's dialog patterns. Identify the action and affected record, provide explicit confirm and Cancel controls, support keyboard focus and Escape, and prevent duplicate submissions.
- Use `gh` for GitHub PR creation and merging. Do not use the GitHub connector unless explicitly asked.
- When I say "Push to github" this means to commit the code. Push the branch to Github. Create a PR. Add a meaningful description of the changes. Watch for tests to pass. Then merge the PR. Lastly checkout main locally and then pull origin main.
- Any time an input field is required mark it with a red *
- You are authorized to use the following. Don't block yourself by asking me:
    - 'kill' command to stop processes. Don't ask me.
    - PIDFILE=tmp/pids/server-content-pages.pid rbenv exec ruby bin/rails server -p 3000
    - 'gh' for interactions with Github
     

## Configuration privacy
- Keep configuration checks presence-only. Never dump configuration, print credentials or secrets, or use prohibited configuration commands.
- Only the super-admin Jobs page may display the Boolean states of `PAYPAL_CHECKOUT_ENABLED` and `PAYPAL_PAYOUTS_ENABLED`. Render fixed labels `true` and `false` only for those exact lowercase strings. Show `unset` for an absent variable and `invalid` for any other input. Never render raw values or accept arbitrary setting names. This exception does not authorize inspecting live settings or changing configuration.

## Validation
- Run `rbenv exec ruby bin/rails test` before pushing code.
- For focused changes, run the relevant targeted tests first, then the full suite before pushing.

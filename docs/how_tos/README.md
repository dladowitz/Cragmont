# Public How-To

Visitors can read published articles at **Help → How-To Articles** without signing in. In **Admin → Support → How-Tos → Public Articles**, choose **New public article**. Select **Member**, **Non-member** or both to describe who can do the task. Anyone can read the published steps and screenshots. Check for private information before publishing. As with internal articles, saving changes to a published article immediately updates the reader.
Use Desktop and Mobile to edit separate steps and screenshots under one title and publication status. Switching preserves unsaved changes. Readers can switch versions and download the selected version as a PDF.


## Password reset article

The release migration installs **Reset your password** with three reviewed, empty form captures from `db/data/password_reset`. It leaves existing public articles with that title untouched, including drafts. Internal articles are separate.

For local databases created by loading the schema, run `rbenv exec ruby bin/rails runner script/seed_password_reset_guide.rb` after migrating. The runner only targets the default development database.

To refresh the examples, run `CAPTURE_HOW_TO=password_reset rbenv exec ruby bin/rails test test/system/public_how_tos_test.rb`. The browser test uses a test fixture without sending email. Inspect the ignored captures in `docs/how_tos/password_reset` before copying any approved public examples to `db/data/password_reset`. Existing published articles are edited through the admin interface.

# Internal How-To

Anyone with existing admin access, including an assigned coordinator, can search, read, edit and publish every how-to article. The **Permissions needed** section describes who can do the task. Check policies, controller authorization and conditional UI for each action, especially when roles or assignments change mid-task.

## Dictate a request to Codex

Use device dictation in Codex. For example, “Draft a how-to article about adding a participant. Verify who can do it, capture the two payment choices using test accounts and leave it for review.” For a revision, say “Update the participant article’s coordinator warning and replace the fourth screenshot. Keep the current status.” For publication, separately say “Publish the participant article version I reviewed.”

1. Use the signed-in admin session in Admin → Support → How-Tos → Admin Articles (`/admin/how-to`). Search first. Open Edit or New admin article. Confirm the task against the current app and include verified permissions, consequences and any unresolved gaps. Never send messages or initiate real payments for a capture.
2. Use synthetic test fixtures and a local browser. For the participant workflow, run `CAPTURE_HOW_TO=1 rbenv exec ruby bin/rails test test/system/how_to_capture_test.rb`. The capture helper outlines each control before saving the real browser region. Check each image for cropping, secrets, private details and obsolete labels. Captures go into the ignored docs/how_tos/participant directory. Keep all article sources and screenshots out of Git.
3. Enter the title and select all roles that can perform the task. The six choices are **Super Admin**, **Site Admin**, **Finance admin**, **Trip admin**, **Technical admin** and **Campsite coordinator**. Any one selected role qualifies. These labels describe the task and never grant access. Put assignment limits and exceptions in the steps. At least one saved role is required to publish or save a published article.
4. Write one action per step. Paste or upload screenshots and reorder as needed. Select **Save article** to review the saved result. New articles start in Draft. Saving keeps the current status. On a Published article, every save updates the reader immediately. There is no separate unpublished revision.
5. **Publish** uses the last saved content and leaves unsaved edits in the editor. In Edit article, **Set to draft** saves all current edits and takes the article offline in one transaction. In the reader, **Set to draft** changes only the status. Change status only on explicit instruction. If asked to prepare private edits for a published article, prepare a separate local proposal without saving over the live article. Setting it to Draft removes the published reader view. All admins can still preview and edit drafts.

To reuse a saved article, open its reader or preview and choose **Duplicate**. The editor opens an independent draft with a “Copy of” title, the same roles and steps, and its own screenshots. Rename it and save your changes.

## Formatting instructions

Use Markdown in the instructions. Bold the exact navigation path, including the separators, and the labels people should click or select. For example, write `In **Admin → Trips**, select **Add Participant**.` For a clickable link use `[**Trips**](/admin/trips)`. Keep existing destinations and surrounding wording intact. Leave arrows in other prose alone.

Instructions support headings, lists, links, quotes, tables and code. Titles support inline emphasis and code. Write self-contained instructions so readers can follow every step without seeing the screenshot. Upload screenshots through the editor instead of embedding external images. Select a screenshot to enlarge it on the page. Use browser zoom for closer inspection. Close with ×, Escape or a tap outside the screenshot viewer.

## Screenshot context

Display every example URL with the canonical production HTTPS origin, for example `https://www.cragmontclimbing.com/admin/trips/1`. Keep captures local with synthetic data. Frame each capture with a Chrome-style tab, navigation controls and a rounded address bar containing the production origin and a verified safe example path. Include the frame even on close crops. Reuse `test/support/how_to_browser_frame.html` as in the participant capture test. Label the illustrations as local sample data with example addresses. Check that the full URL fits and that no controls are obscured. Never show a local IP address, localhost, port, staging domain, query string or fragment. Omit signed links, tokens, private identifiers and credentials, including in paths. Verify the displayed text before saving. The example address is a label only. Do not visit production to capture it.

Use muted purple (`#7045a5`) for annotation arrows and 4.5px outlines. Keep the app’s own colors, including red required-field stars, and browser controls unchanged. Start with a wide shot of the page title, surrounding navigation and the highlighted action. For dialogs, keep the full dialog boundary and the dimmed page visible around it, with the browser frame above the page. Use `CAPTURE_HOW_TO=dialogs` to refresh just Steps 2–5. Open decision menus so all choices are readable alongside the setting that reveals them. The participant capture uses Chrome’s in-page picker for the real select during capture only. Verify every screenshot at preview size.

## Repeatable local authoring

Use a local development database with migrations applied. The runner invokes the same save and status methods as the editor. It is a developer tool with direct database access. Use the authenticated UI for shared environments.

```sh
rbenv exec ruby bin/rails db:migrate
rbenv exec ruby bin/rails runner script/how_to.rb new docs/how_tos/participant/how_to.yml
```

Create the local YAML file before running the new command. For example, after capturing the participant workflow, use this structure in the ignored participant directory.

```yaml
title: Example task
permissions: [Trip admin]
steps:
  - text: "Select **Example**."
    file: site.png
```

Run new once. It creates a distinct unpublished article and prints its preview path and version. No startup import overwrites edits. Sign in with an existing local admin to open that path.

For later edits, substitute the actual ID and current version below. Inspect first and copy the current YAML to a local file under tmp. Preserve existing image_id values to keep images, omit them to remove images or set file to a PNG or JPEG filename beside the YAML to replace one. Use the same title, permissions and steps structure as the example below. A revision replaces the entire saved article and keeps its current status. Use a YAML list for permissions with the exact labels above, such as `permissions: [Trip admin, Campsite coordinator]`. Never overwrite a customized article with a template.

```sh
rbenv exec ruby bin/rails runner script/how_to.rb inspect 1
rbenv exec ruby bin/rails runner script/how_to.rb revise 1 1 tmp/revision.yml
```

For an explicitly requested status change, use one command with the reviewed version. Both commands keep the saved text and screenshots. A stale version is rejected. Reconcile with the latest article before retrying.

```sh
rbenv exec ruby bin/rails runner script/how_to.rb publish ID REVIEWED_VERSION
rbenv exec ruby bin/rails runner script/how_to.rb move-to-draft ID REVIEWED_VERSION
```

## Initial private migration

The one-time rollout accepts two reviewed published articles with five and four illustrated steps. Keep the bundle out of files, command arguments, source control and logs. In a trusted local runner, verify IDs, titles and lock versions, then call `HowToTransfer.pack(records)` in the reviewed order. Pass the resulting line and a newline directly as stdin to a non-TTY one-off process running `bin/rails runner script/import_how_tos.rb publish-pair`. Never print the line. Use only the verified ID and screenshot-count summary. This privileged operator action requires explicit authorization to publish both articles.

The transaction checks transport integrity, validates the images and roles, assigns fresh IDs and compares the saved text and each PNG byte for byte. An exact retry returns the same IDs. Any conflicting or partial existing set stops the operation. Subsequent edits use the normal admin editor.

## Transfer a single published admin article

Only on an explicit publication request, verify the selected local article ID, title, published status, roles, image count and lock version. Hold `HowToTransfer.pack([article])` in memory and compare it with the current locked record before sending. Never regenerate a reviewed article from an earlier YAML draft. Keep private bundles out of files, logs, terminal output, command arguments and Git.

After deploying the importer, send the packed line and newline over private stdin to a non-TTY one-off process running `bin/rails runner script/import_how_tos.rb publish-one`. This mode supports a single illustrated admin article with one screenshot per step. It creates a published admin copy with new local IDs, checks the saved text, roles and all screenshot bytes, and returns only the verified ID and screenshot count. An exact retry is read-only. A conflicting title, draft or different content stops the transaction. Resolve conflicts in the admin editor.

## Screenshot storage

The public and admin image routes check article access before serving bytes. Keep using those routes in articles. Staging and production use the shared Bucketeer bucket with separate environment prefixes and random file names.

Each new screenshot is initially saved with its article. After commit, Solid Queue uploads it to Active Storage, downloads it for a byte comparison and clears the temporary PNG only after verification. Failed uploads leave the database copy readable. Removing a screenshot schedules its file for deletion. Duplicating an article creates independent screenshots.

After deploying, run `bin/rails how_to_images:backfill` in the target environment. It processes one screenshot at a time, verifies existing attachments on retries and retains every legacy PNG as a fallback. Rerun to confirm the verified count and zero failures. The original database space remains allocated in this phase.

Before rolling back to a release without attachment support, pause article edits and let screenshot jobs finish. Run `bin/rails how_to_images:restore` on the attachment-aware release and confirm success before reverting. It restores missing database copies without removing any attachments.

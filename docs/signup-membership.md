# CCC Members lookup on signup

Public signup signs the user in immediately as a participant. A background job checks the normalized signup address against **CCC Members** (`members@cragmontclimbingclub.org`). There is no verification email. Anyone who knows an unregistered member address can claim its signup priority, waitlist priority and applicable processing fee treatment. A successful match can also reveal that the address belongs to the group. Consider these consequences before enabling this integration. No roles, admin permissions, existing accounts or Google identities are linked or granted.

## One-time setup by an authorized operator

1. In a dedicated Google Cloud project, enable the Admin SDK API. Create a dedicated service account without project roles, enable Workspace domain-wide delegation for it and note its numeric client ID.
2. Choose a Workspace account with the Groups read privilege and access to the target group as the delegated subject. Avoid a super-admin subject.
3. A Workspace super admin opens **Security → Access and data control → API controls → Manage Domain Wide Delegation → Add new**. Authorize the numeric client ID with only `https://www.googleapis.com/auth/admin.directory.group.member.readonly`. This scope can read membership beyond one group. The server fixes the membership group in code. Protect the delegated credential accordingly.
4. Provision the service account's JSON key directly into the worker's secret store as `CCC_DIRECTORY_SERVICE_ACCOUNT_JSON`. Set `CCC_DIRECTORY_SUBJECT` to the delegated account's primary email. Never commit, print, paste into chat or share the key. Restart the worker with those settings. If keys or delegation are prohibited, leave the integration disabled.
5. Before live use, test approved fresh accounts in a nonproduction environment, one active direct member and one nonmember. Confirm membership flags and unchanged roles. No roster import or backfill is needed. To disable, revoke the delegation and key and remove the worker settings. Existing grants need separate manual review.

## Behavior

Only successful public account creation with an email schedules a job. Its argument is the local user ID. No public lookup endpoint exists. The worker uses a single [members.get](https://developers.google.com/workspace/admin/directory/reference/rest/v1/members/get) per attempt and requests only email, type and status. Only an ACTIVE USER whose returned email matches the signup address ignoring case qualifies. An alias resolving to another address, a group, a suspended user or a 404 grants nothing. Missing status also grants nothing. Check external member behavior during rollout.

The nullable users.directory_membership_status field tracks pending, matched, not_found or unavailable. Missing credentials, API failures and unusable replies leave participant access in place. The job retries unavailability after one and two minutes, then stops. A failed enqueue leaves the account usable. Review failures manually in Admin → Users. No periodic synchronization occurs. Leaving the Google group does not revoke a prior grant automatically.

A changed email or deleted account cancels pending work and removes automatic membership. Changing back does not restart the lookup. Saving an explicit membership decision while pending overrides the job. Legacy and manually assigned memberships remain independent. The lookup excludes guest creation, account recovery, existing sign-ins, admin creation and profile edits.

[Google's service account delegation instructions](https://developers.google.com/identity/protocols/oauth2/service-account)

## Optional admin changes to CCC Members

The signup reader remains read-only. This separate integration handles only an authorized edit to an existing account in **Admin → Club → Users → Edit user**. Changing Club member from No to Yes requests a regular Google membership. Changing Yes to No requires **Save and remove** in the confirmation dialog. Cancel or Escape leaves the form unsaved. Creation, role changes alone, unrelated edits, signup checks, recovery and deletion never initiate writes to CCC Members. There is no bulk reconciliation or continuous sync from Google.

### Enable the writer separately

Keep `CCC_GROUP_WRITES_ENABLED` unset or false during setup. Choose one credential pair.

- **Shared accounts.** Set `CCC_GROUP_REUSE_DIRECTORY_CREDENTIALS=true` to use both `CCC_DIRECTORY_SERVICE_ACCOUNT_JSON` and `CCC_DIRECTORY_SUBJECT`. Edit the existing client ID in domain-wide delegation. Keep the read-only scope for signup and add the membership scope below. No second key is needed. The same key can now request write access, so protect every copy of it.
- **Separate accounts.** Leave reuse unset. Create a separate delegated service account with no Cloud project roles. Grant its numeric client ID only the membership scope below. Store its key as `CCC_GROUP_WRITER_JSON` and its Workspace subject as `CCC_GROUP_WRITER_SUBJECT`. Neither mode fills missing settings from the other pair.

The writer requests `https://www.googleapis.com/auth/admin.directory.group.member` for [members.insert](https://developers.google.com/workspace/admin/directory/reference/rest/v1/members/insert) and [members.delete](https://developers.google.com/workspace/admin/directory/reference/rest/v1/members/delete). The selected Workspace subject needs permission to read, add and remove members. Groups Editor includes those privileges. Use the narrowest available assignment covering CCC Members. Google access can extend beyond this group even though the app fixes the group and never updates roles.

Before enabling, check for pending changes and allow them to finish disabled or expire. Only with explicit approval, set `CCC_GROUP_WRITES_ENABLED=true` on the worker and restart it. Only production can use live group writes. Development and staging block changes even when the flag is set. Tests inject simulated settings. Disabled changes do not replay automatically.

To stop writes, turn off the write flag and restart the worker. Remove the membership write scope from delegation. With shared accounts, preserve the read-only scope and key for signup and restore the bot's prior permissions. With separate accounts, revoke the standalone writer grant and key. Existing Google memberships remain unchanged.

### Review and limitations

- Cragmont saves local membership independently. Refresh the admin user page for the latest result and previous requests. Each audit entry records local target and requesting admin IDs, a keyed address fingerprint, direction, timestamps, attempts and outcome. Only admins authorized to edit the user see this history. Queue payloads contain only the change ID.
- Save address changes separately. Verify the current address belongs to the participant before changing membership. Email ownership is not verified on signup. A changed address cancels pending work and never migrates Google memberships. Manually review any earlier address. A disabled, blocked, failed or expired request does not roll back the local decision. Check Google directly before correcting discrepancies. Do not toggle the flag back and forth to replay a failed change.
- Newer decisions supersede pending changes. Each attempt locks the user and checks the address fingerprint, current membership, administrator authority and 15-minute expiry. Transient errors and concurrent conflicts get up to two further attempts after one and two minutes. Every attempt reads the entry again. A member-specific 404 permits insertion or confirms absence. For a new email, Google can also return a single 400 error with reason `required` and message `Missing required field: memberKey`. Only an explicit addition can proceed to a create-only insert in that case. It never authorizes removal or confirms absence. Other bad requests, group errors, ambiguous 404s and unreadable replies stop the operation.
- Existing owners, managers, groups, aliases resolving to a different address and unrecognized roles are left alone. Removal requires an exact direct USER with role MEMBER, its stable ID and an ETag. Requests send If-Match. Google does not document an atomic role-conditional delete on this endpoint. Avoid concurrent edits in Google during a sync. A timeout can leave the remote result uncertain. A local reversal cannot recall a request Google has already received.
- The member-only scope cannot establish whether an absent address is itself a group or alias before insertion. Only submit a known individual primary address. An unexpected insert response requires manual review and never triggers automatic cleanup. Indirect access through nested groups is unaffected. Google may send notifications or group mail when membership changes.

## Discussion and volunteer groups

The Everyone Email Group is independent of CCC Members. The signup checkbox starts checked. A missing or cleared checkbox never requests enrollment. For a checked submission, only a member-specific missing-address result from CCC Members schedules enrollment. An active member, alias, protected record, or inconclusive response skips automatic enrollment. Requests expire after 15 minutes and retry transient failures twice. A newer Profile choice supersedes pending work. No roster is imported.

Profile shows the current address’s discussion group status. On Edit profile, change the checkbox and select Update profile to leave or rejoin. Owners and managers see their role and must manage it in Google Groups. Unchanged checkboxes do not sync. Saved profile email changes do not move a subscription. Because signup and email changes do not verify mailbox ownership, someone could use an unclaimed address to change its group subscription. Review this risk before enabling public writes. In Google Groups, keep the standard unsubscribe footer enabled under Group settings → Email options.

Site Admins and Super Admins see direct memberships under Cragmont site roles on User details. They can adjust the Everyone Email Group, Welcome Wagon and Leaders in CCC Google Groups on Edit user, using Update User. Only changed, available checkboxes can write. A signed form ties the original selections to the admin, user and saved address. Other roles cannot fetch these lists or submit changes. Group access never grants website roles or CCC membership.

All three email lists use the same write gate as the CCC Members writer. With production writes enabled, creating an opted-in nonmember account or saving a changed checkbox affects the real group. Use simulated Google responses in tests. Verify permissions separately for each group before rollout.

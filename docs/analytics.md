# Analytics and crash reporting

Who Gave What records anonymous product events with [PostHog](https://posthog.com) and crashes,
hangs and handled failures with [Sentry](https://sentry.io). Both run through one
`AnalyticsGateway` owned by the composition root; features never talk to an SDK directly.

## What is recorded

Every event carries categories and counts only. Names, gift titles, amounts, photos and exact
dates are never part of an event or a crash report. (The separate cloud icon suggestion still
sends the typed gift name and the currency to TypeSafe AI through the WhoGaveWhat server.) There
is no opt-in or opt-out for either: analytics, crash reports and cloud suggestions are always on
outside the cases listed under "When nothing is sent". The full list lives in
`WhoGaveWhat/Models/AnalyticsEvent.swift`;
`AnalyticsEventCatalogTests` keeps names and keys in snake_case.

| Event | Properties | Fires when |
|-------|------------|------------|
| `tab_selected` | `tab` | A tab bar tap changes the tab, or Settings opens from Home (`settings`) |
| `gift_sheet_opened` | `mode` create/edit, `source` welcome_card/insights_welcome/floating_button/toolbar_button/gift_detail/person_detail | The Add or Edit gift sheet opens; `floating_button` is the add button in the tab bar; `person_detail` (the tab bar or toolbar button over a person's screen) opens it with that person already in it |
| `gift_sheet_closed` | `mode`, `outcome` saved/cancelled | The sheet closes. A failed save keeps it open, so it is not an outcome |
| `gift_picker_opened` | `picker` giver/recipient/occasion/date | A picker opens inside the sheet |
| `gift_icon_cycled` | `position` (index in the cycle, 0 = first), `from_ai` | A tap on the gift's icon shows the next icon and keeps it as the user's pick. The cycle starts with the icon shown before the first tap (the AI's icon, or an earlier pick), then the AI's other ranked icons in score order and then 🎁 (`from_ai` true), or, without them, the icon shown before, the automatic one and 🎁 (`from_ai` false). A tap before the answer fires it once the answer arrives, or when Save commits that waiting tap first |
| `gift_price_edited` | `had_estimate` | The first edit of the price field in a sheet |
| `gift_suggestion_completed` | `provider` cloud/on_device (whichever answered; cloud when none did), `outcome`, `has_icon`, `has_price`, `latency_ms`, `after_save` | An icon/price inference returns. `after_save` is true when Save had already closed the sheet: the app kept the request running and gives the saved gift the icon (never the price) |
| `occasion_added` | – | A custom occasion is typed |
| `gift_people_swapped` | – | Choosing the person from the other side in the gift sheet turns From and To around |
| `gift_save_attempted` | `mode` | Save is tapped with a complete form; `gift_saved` or `gift_save_failed` follows |
| `gift_saved` | `mode`, `direction` received/given/unrelated/no_viewpoint, `icon_source`, `value_source` user/estimate/none, `occasion` (built-in key or `custom`), `currency` (the gift's own ISO code, never its amount), `paid_by_you`, `date_offset`, `gifts_count` | A gift is stored |
| `gift_save_failed` | `mode` | The store refused the gift, or the records on screen could not be reloaded first; the sheet stays open with everything entered and Save can be tapped again |
| `gift_deleted` | `source` home/person_detail/gift_detail, `gifts_count` | A gift is removed (not after a failed deletion, which only reports `delete_gift`) |
| `gift_detail_viewed` | – | A gift screen appears |
| `person_detail_viewed` | `is_self`, `gifts_count` | A person screen appears |
| `person_created` | `source` people_tab/people_welcome/gift_picker, `people_count` | A new person is stored (not a duplicate name) |
| `person_updated` | `name_changed`, `photo` added/replaced/removed/unchanged | The person editor saves |
| `person_deleted` | `source` people_list/person_editor, `gifts_removed`, `people_count` | A person is removed (not after a failed deletion, which only reports `delete_person`) |
| `viewpoint_changed` | `is_set` | "This is me" is switched |
| `insights_person_picked` | `slot` compareA/compareB | An Insights picker choice |
| `insights_year_changed` | `is_current_year` | The Insights year menu |
| `year_review_opened` | `is_current_year`, `gifts_count` (gifts in the reviewed year) | The year review opens from the gift button on Home |
| `year_review_shared` | – | Share is tapped on the review's last page; whether the picture was sent is not known |
| `currency_changed` | `currency` | Settings → Default currency (applies to new gifts only) |
| `privacy_policy_opened`, `licenses_opened` | – | Settings → About |
| `data_exported` | `people_count`, `gifts_count` | Settings → Export all data wrote the file for the share sheet |
| `data_restored` | `source` icloud/file, `people_added`, `gifts_added`, `into_empty_journal` | A backup was added to the journal (Home's restore offer, Settings → Restore from iCloud, or Import from file) |
| `icloud_backup_toggled` | `is_on` | Settings → iCloud backup is switched |
| `agent_access_toggled` | `is_on` | Settings → Agent access is turned on by a sign-in or its switch, or off by the switch or by deleting the data from the server. A session the server ended is not counted |
| `agent_changes_applied` | `added`, `changed`, `deleted` | A sync brought changes of people or gifts from the server; people and gifts are counted together, and a deleted person's gifts count too |
| `app_opened_from_spotlight` | – | The Spotlight launcher opened the app |
| `review_prompt_requested` | `active_days`, `days_since_first_launch`, `gifts_count`, `people_count`, `request_number` | The app asked iOS for the App Store rating sheet (see [rating prompt](rating-prompt.md)); iOS may not show it |

PostHog adds its own `Application Installed / Opened / Updated / Backgrounded` events. Every event,
those captured during SDK setup included, gets `app_environment` (appstore/testflight/debug) from a
before-send hook, and these super properties: `gifts_count`,
`people_count`, `has_viewpoint`, `currency` (the default currency for new gifts). The same values travel to Sentry as the
`app_state` context, and every product event becomes a Sentry breadcrumb.

Handled failures (`AnalyticsFailure`) go to Sentry only, tagged with `operation`: `open_store`
(the store could not be opened at launch or on Retry; extra `attempt`), `migrate_gift_currency` (the store
opened but could not save the currency of gifts from 1.2.0 and earlier; they still show in it and the next
open tries again), `load_gifts` and `load_people` (extra `has_snapshot`: whether earlier records stay on
screen), `save_gift`, `save_late_gift_icon` (an icon that arrived after Save could not be stored; the gift keeps
the icon it was saved with), `delete_gift`, `create_person`, `update_person`, `delete_person`,
`load_person_photo`, `cloud_icon_request`, `cloud_icon_decode`, `on_device_inference`, `spotlight_index`,
`read_backup` (the journal could not be read for a backup or export), `write_backup` (the iCloud backup
could not be written; once per launch), `restore_backup` (extra `source`: the store refused a restore,
nothing was added), `sync_agent_changes` (agents' changes could not be fetched or stored; extra `status` and `code` when
the server refused), `save_agent_sync_state`, `set_aside_backup` (the iCloud copy before agents' deletions could not be
written, so they were not applied), `agent_sign_in`, `agent_access_switch`, `agent_data_deletion` (each of these six once
per launch), `export_data` and `share_year_review` (the picture could not be made).
A duplicate person name, being offline, cancellation, and an agent access server that is full, busy or no longer knows
the session or the passkey are ordinary and are not reported. A change
refused because the records could not be reloaded first is reported once, as that load failure.

## When nothing is sent

- The Simulator and verification launches (any `KS_` environment variable) never start the
  SDKs. Debug builds additionally log every call to the unified log
  (`subsystem pro.ziganshin.WhoGaveWhat`, category `Analytics`); a Debug build on a real device
  does report, tagged `app_environment = debug`, so a run from Xcode can be checked in PostHog
  (filter it out of product dashboards).
- A missing key leaves that service off.

## Keys

The keys are public client identifiers and live in the `WhoGaveWhat` target build settings, both
Debug and Release, exposed through `Info.plist`:

| Build setting | Info.plist key | Value |
|---------------|----------------|-------|
| `POSTHOG_API_KEY` | `PostHogAPIKey` | The project API key (`phc_…`); set to the EU Cloud project |
| `POSTHOG_HOST` | `PostHogHost` | `https://eu.i.posthog.com` (set); empty would also mean EU |
| `SENTRY_DSN` | `SentryDSN` | The DSN of the `whogavewhat-ios` project in the `danis-ziganshin` org (Sentry EU) |

Set them in `WhoGaveWhat.xcodeproj/project.pbxproj` (or Xcode → target → Build Settings → User-Defined)
and commit; the TestFlight lane builds from the committed project.

The packages are pinned to "up to next major" ranges, and the committed
`WhoGaveWhat.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved` holds the exact versions
that tests and release builds use. To update them, choose File → Packages → Update to Latest Package
Versions in Xcode and commit the changed file.

## Crash symbols

The TestFlight workflow uploads the archive's dSYMs after a successful `deploy` when these exist in
the `testflight` environment:

- secret `SENTRY_AUTH_TOKEN`, an organization auth token with the `project:releases` and
  `project:write` scopes;
- variables `SENTRY_ORG` (`danis-ziganshin`) and `SENTRY_PROJECT` (`whogavewhat-ios`), already set.

Only Error Monitoring is used: tracing, profiling and session replay stay off (the SDK defaults;
`SentryCrashReportingGateway` never sets a sample rate).

The step runs whenever the run archived a build, even if a later distribution step failed, and
the archive's dSYMs are also kept as the `dsyms-RUN_ID-ATTEMPT` workflow artifact for 90 days. It
downloads the pinned `sentry-cli` release binary and checks its SHA-256 before running it. Without
the secret and variables it prints a skip notice and the release continues; crashes then show
unsymbolicated frames until the symbols are uploaded by hand with
`sentry-cli debug-files upload PATH/dSYMs`. Release builds produce dSYMs
(`DEBUG_INFORMATION_FORMAT = dwarf-with-dsym`).

## Checking live data

Agents and humans read PostHog and Sentry from the terminal with the vendors' own CLIs; neither
tool's credentials are in the repository.

PostHog: `scripts/posthog-cli.sh` wraps [posthog-cli](https://github.com/PostHog/posthog-cli)
(`npm install -g @posthog/cli`, or the script falls back to `npx`). It uses a personal API key
(PostHog → Settings → User → Personal API keys, preset "MCP Server", scoped to the WhoGaveWhat
project; the value starts with `phx_`) that lives only in Danis's SOPS vault,
`~/workspace/home/secrets/whogavewhat/posthog-cli.env` (MacPro, MacAir and Raspi open it; no plaintext
copies since 2026-11-15). The script decrypts it with `sops` into the CLI's environment; the script
header shows the three lines of that file, with project id `320692` and host `https://eu.posthog.com`.
To rotate the key: `sops edit` that file, then commit and push in `secrets`.
`scripts/posthog-cli.sh api --agent-help` prints the agent guide; `execute-sql` runs HogQL, for
example the events of the last day:

```bash
scripts/posthog-cli.sh api call --json execute-sql \
  '{"query":"SELECT event, properties.app_environment AS env, count() FROM events WHERE timestamp > now() - INTERVAL 1 DAY GROUP BY event, env ORDER BY 3 DESC"}'
```

Sentry: the [`sentry` CLI](https://cli.sentry.dev) (`curl https://cli.sentry.dev/install -fsS | bash`,
or `npm install -g sentry`) with the `sentry-cli` skill in `.agents/skills`.
Authenticate once per machine with `sentry auth` (browser device flow) or
`sentry auth --token TOKEN`, where the token is a User Auth Token (Sentry → User settings → User
Auth Tokens) with `org:read`, `project:read`, `event:read` and `team:read`; the organization token
used by CI has only `org:ci` and cannot read events. `.sentryclirc` carries the org and project, so
`sentry issue list` and `sentry event list` need no arguments.

Keep the Sentry token in a password manager (Danis: the Passwords app on the Mac). It and the PostHog key are
personal read keys, separate from the public client keys above and from `SENTRY_AUTH_TOKEN` in CI.

## App Store privacy

`WhoGaveWhat/PrivacyInfo.xcprivacy` declares Product Interaction, Crash Data, Performance Data and
Other Diagnostic Data, not linked to the user and not used for tracking. Keep the App Store Connect
answers in [app-store.md](app-store.md) and the privacy policy in step with that list.

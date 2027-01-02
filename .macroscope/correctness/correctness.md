---
include:
  - "**/*.swift"
  - "**/*.xcstrings"
  - "**/*.strings"
  - "**/*.entitlements"
  - "**/*.plist"
  - "**/*.xcassets/**"
  - "**/*.xcscheme"
  - "**/Package.resolved"
  - "WhoGaveWhat.xcodeproj/project.pbxproj"
  - ".github/workflows/**"
  - "scripts/**"
  - "fastlane/**"
  - "Gemfile"
  - "Gemfile.lock"
exclude:
  - "WhoGaveWhat.xcodeproj/xcuserdata/**"
---

# Shared WhoGaveWhat review policy

This file is the authoritative repository-specific review policy shared by Macroscope, CodeRabbit, and Codex.

Review for concrete correctness, persistence, concurrency, localization, target-configuration, and user-visible regressions. Do not report formatting or style preferences. Do not request compatibility layers or speculative abstractions. The app has shipped, so a store written by any earlier release must still open without data loss; `StoreFixtureMigrationTests` opens a fixture written by each shipped schema version. If a rule is unrelated to the changed code, ignore it. If there is no concrete issue, report no findings.

## Architecture and state

- This is a SwiftUI app designed for iOS 26 that still runs on iOS 18.4 and later. SwiftUI and UIKit APIs newer than iOS 18.4 go through one `#available` wrapper in `WhoGaveWhat/DesignSystem/PlatformCompatibility.swift`, with an iOS 18 fallback; flag direct uses in feature code. Gateways and persistence code gate iOS 26-only frameworks or behavior inline with an iOS 18 fallback (FoundationModels). Keep feature UI and local presentation state in `WhoGaveWhat/Features`, framework-independent values in `Models`, scenarios in `UseCases`, persistence and service contracts in `Gateways`, SwiftData records and container setup in `Infrastructure`, and reusable visual primitives in `DesignSystem`.
- Feature views must use the existing use cases and gateway protocols for business and persistence operations. Flag direct SwiftData access from feature views or persistence records leaking into value models and use-case interfaces.
- App navigation and shared dependencies are owned by the composition root and router. Flag duplicated stores, routers, or feature-local dependency construction that can split application state.
- UI-bound models, gateways, and mutations run on the main actor. Flag work that can update observable UI state or a `ModelContext` from the wrong actor.

## Gift and persistence invariants

- A saved gift has nonempty trimmed text, distinct existing giver and recipient IDs, a stable ID, and a stable `createdAt` when edited. Its direction is never persisted: it is derived from the giver and recipient relative to the optional `selfPersonID` viewpoint, and is nil when there is no viewpoint or it is not an endpoint.
- SwiftData writes must either save the full intended mutation or roll the context back and surface the error. Flag swallowed persistence failures, partial relationship updates, or deletes that leave related gifts invalid.
- People are one flat, equal value model with no household, family, or contact roles; the only distinction is the optional single `selfPersonID` viewpoint, which must be cleared when that person is deleted. Creating, renaming, and deleting people must preserve gift endpoint validity and the product's explicit delete behavior.
- The deliberately named `WhoGaveWhatSwiftData` store and the plain-value-model boundary are intentional. Do not introduce legacy imports, migration scaffolding, or alternate containers without a current product requirement. A store that cannot be opened is reported and left intact, never deleted, moved or recreated; the root offers Retry. Gifts and people are published together as one snapshot, a failed load keeps the previous snapshot and the viewpoint, and the empty-journal welcomes need a loaded snapshot.
- Home timelines, person totals, and insights must agree on direction, dates, values, and filtering. Flag changes that make the same gift count differently across those views.

## Product behavior and localization

- There is no onboarding, and the only sign-in is the optional passkey of agent access: the app opens on Home, which shows a welcome card with an "Add a gift" action while there are no gifts (the tab bar's add button appears once there is a person or a gift); People (Add yourself, Add someone else) and Insights (Add a gift) show their own welcome cards while they are empty. Gift and person records are stored on the device; besides that, the only copies are the server's, when the person turned on agent access (below), and the user's own iCloud backup (`ICloudBackupService`), plain files in the app's iCloud container outside `Documents` (not CloudKit, not shown in iCloud Drive), on by default with a switch in Settings → Backup, never written by `KS_` verification launches (except the Debug-only `KS_BACKUP=local` folder) or before the journal has loaded; the developer cannot read it. Export (`.whogavewhat` file) happens only when the user shares it. Outbound data to services the developer runs is limited to three channels. Two are always on with no in-app opt-in or opt-out: the cloud icon and price suggestion, which sends just the gift name, the currency and a random app ID through the WhoGaveWhat server to TypeSafe AI; and anonymous analytics and crash reports through the single `AnalyticsGateway` (PostHog, Sentry), which carry only the fixed categories and counts in `AnalyticsEvent`, never names, gift titles, amounts, photos or exact dates. The third is agent access (`AgentAccessService`, `journal-worker/`): TestFlight and Debug builds only, off until the person signs in with a passkey in Settings → Agent access, it keeps a copy of the people and gifts without photos and birthdays on the server, and nothing is sent before the sign-in, while the switch is off or after "Delete data from the server"; agents' deletions are applied only after a copy of the journal was set aside in iCloud, when the iCloud backup is on and available. Flag event properties or failure reports that could carry such text (including raw `Error` values with `userInfo`), SDK calls outside the gateway, reporting from Simulator or `KS_` verification launches, and anything that implies authentication, protected or synchronized data without implementing that boundary.
- Preserve the add/edit validation rules and every success, failure, cancellation, and dismissal path. User-visible failures must not be silently discarded.
- User-visible copy belongs in the String Catalog or localized InfoPlist resources. English and Russian entries, format arguments, pluralization, and the correct bundle/target must remain consistent.
- Reuse established design-system tokens and components when they carry product behavior or accessibility. Flag clipped content, inaccessible controls, broken dynamic layout, or missing accessibility semantics introduced by a UI change.

## Project and validation

- When resources, files, build settings, signing, or dependencies change, verify target membership and Debug/Release behavior in `WhoGaveWhat.xcodeproj/project.pbxproj`.
- Require focused tests for changed use-case contracts, direction and validation logic, persistence transactions, routing, aggregation, or date/formatting behavior. Do not demand tests that duplicate compiler or framework behavior.
- Repository validation uses direct Apple tools through `scripts/run-unit-tests.py` locally on macOS and `.github/workflows/tests.yml` in CI; there is no XCUITest gate. UI changes also require walking the changed scenario on a simulator (`scripts/simulator-app.sh`, then the `visual-acceptance` skill) and visually checking its screenshots.

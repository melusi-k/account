# Repository engineering rules

## Product and scope
- The product name is `account` (lowercase).
- Product principle: **Accountability without judgement.**
- Treat PRD-001 and the owner-approved Phase 1 acceptance matrix as the product source of truth.
- Do not invent commitment answers, silently skip eligible commitments, shame users, or introduce scores/streaks.
- Keep Phase 1 local-first and single-user. Do not add an app-operated backend, analytics, bank linking, payments, sharing or collaboration without an explicit product decision.

## Architecture
- SwiftUI is the presentation layer. Keep accounting rules in deterministic, independently testable domain types/services.
- SwiftData is the local persistence layer. Persisted product models live in the explicit AccountSchemaV1 schema and migration plan; follow the owner-approved BL-01 contract for stable IDs, source/history separation, deletion semantics and migrations.
- Keep source commitments separate from immutable completed-account snapshots.
- Use stable identifiers and explicit versioned schema/migration discipline from the first persisted model.
- Represent money with decimal-safe values and preserve original currency/amount. Never use binary floating point for financial calculations.
- Represent accounting dates as local civil dates with explicit calendar/time-zone policy. Do not silently choose unresolved DST or travel semantics.
- Avoid third-party dependencies unless the owner approves them.

## Swift and concurrency
- Use Swift 6 language mode and complete strict-concurrency checking.
- Prefer value types and explicit dependency boundaries.
- Isolate UI state to the main actor where appropriate. Do not hide data races with unchecked sendability or broad actor annotations.
- Keep APIs small and names domain-specific.

## UI and accessibility
- Prefer native SwiftUI controls and navigation.
- Support Dynamic Type, VoiceOver names/roles/focus, semantic light/dark colours, safe areas and accessible target sizes.
- Never communicate status by colour alone.
- Provide clear empty, loading, validation, permission-denied and failure states.
- Respect Reduce Motion and system privacy controls.

## Testing and delivery
- Use Swift Testing for domain and persistence tests; use XCUITest for critical user journeys.
- Test calendar boundaries, recurrence anchors, pause/resume rules, persistence after relaunch and immutable history.
- Map implementation PRs to GitHub issues and acceptance-criteria IDs.
- Record test results against the exact commit/PR head. A green run on an earlier commit is not evidence for a later head.
- CI coverage: the `build-and-test` job runs the whole `Account` scheme test action, which `project.yml` defines as `AccountTests` and `AccountUITests` together. The `thread-sanitizer` and `compile-check` jobs are unit-only. A UI test that has not run in `build-and-test` has not run at all.
- Do not weaken, skip or retry tests merely to obtain a green check.
- Releases follow `docs/RELEASE-POLICY.md`: every merge to main publishes a pre-release from the run that verified its head, and a head whose run was cut owes a release that is recorded in the open.
- Keep `project.yml` as the source of truth and generate the Xcode project with XcodeGen. Never hand-edit generated `account.xcodeproj`.
- Do not commit signing credentials, provisioning profiles, secrets or user data.
- Never change branch protection, rulesets, CODEOWNERS or merge policy without explicit authorisation.
- Never merge a pull request without explicit owner authorisation.

## Localisation
- `Sources/Account/Localizable.xcstrings` is the one place user-facing copy lives once a view is converted. English is the source language and no translation ships yet.
- View literals (`Text`, `Label`, `Button`, section headers) are extracted automatically: write the English sentence in the view and let the catalogue pick it up. Do not hand-write keys for them.
- Anything that is not a plain view literal (computed strings, error reasons, dialog text built from values, copy used outside SwiftUI) gets an explicit key through `String(localized:)` or `LocalizedStringResource`, and the key states the whole sentence, placeholders included.
- Never build a sentence by concatenating fragments or by joining formatted values with English words. Put the whole sentence in the catalogue with placeholders and let the formatter supply each value.
- Money, dates and numbers keep going through the app's own formatters (`Decimal.FormatStyle.Currency`, `CivilDate` formatting). A localised sentence must not assume an English word order around them.

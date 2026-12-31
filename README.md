# account

An iOS app for recording household commitments and, once a month, accounting for them: did you keep each one? It is local-first and single-user. There is no backend, no analytics and no bank linking.

The product principle is **accountability without judgement**. The app records what you say, shows it back plainly, and never scores you, streaks you or fills in an answer you did not give.

## What it is

You write down the commitments you carry: household, car, groceries and other financial commitments, either recurring or once off. Each accounting period, the app asks you about each one and you answer **kept**, **partly kept** or **not kept**, with an optional note.

Answering a period freezes it. A completed period is an immutable snapshot; a later correction is an amendment with its own visible history, never a rewrite of what you said. A month you did not get to stays listed as waiting for answers, so nothing silently disappears.

## Requirements

- macOS with Xcode 26 or later (the project targets iOS 26.0 and watchOS 26.0, Swift 6 with complete strict concurrency).
- [XcodeGen](https://github.com/yonaskolb/XcodeGen) 2.49.0. CI pins that exact version and checks its archive checksum.
- No Apple Developer account is needed to build and run in the simulator: the project sets `CODE_SIGNING_ALLOWED: NO`.

## Build

The Xcode project is generated, not committed. `project.yml` is the source of truth; never edit `account.xcodeproj` by hand, and re-run `xcodegen generate` after adding, moving or renaming files.

```sh
brew install xcodegen        # or download 2.49.0 from the XcodeGen releases page
xcodegen generate
open account.xcodeproj
```

In Xcode, choose the `Account` scheme and an iOS 26 simulator, then Run.

Targets generated from `project.yml`:

| Target | What it is |
| --- | --- |
| `Account` | The iOS app |
| `AccountWidgets` | Widget extension and Live Activities |
| `AccountWatch` | watchOS companion |
| `AccountTests` | Unit tests (Swift Testing) |
| `AccountUITests` | UI tests (XCUITest) |

## Test

The whole `Account` scheme test action runs both suites. CI pins an iPhone 17 Pro on iOS 26.4.1; locally use any iOS 26 simulator you have installed.

```sh
xcodebuild test \
  -project account.xcodeproj \
  -scheme Account \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro' \
  CODE_SIGNING_ALLOWED=NO
```

- `build-and-test` runs both suites and is the gate: `AccountTests` first, then `AccountUITests` with the capture tests skipped (`-skip-testing:AccountUITests/ScreenCaptureUITests`). A red UI test fails the pull request.
- The capture tests in `ScreenCaptureUITests` run in `capture.yml`, nightly or on a manual dispatch, never on a pull request, so a screenshot fault does not gate a merge.
- `thread-sanitizer` and `compile-check` run the unit suite only, so a UI test that has not run in `build-and-test` has not run at all.

## Install on a phone

Builds are not distributed through the App Store or TestFlight. Every merge to main publishes a pre-release on the [Releases page](https://github.com/melusi-k/account/releases) carrying an unsigned `account-v<version>.ipa` and `account-v<version>-INSTALL-SIDELOADLY.txt`.

1. Download and install [Sideloadly](https://sideloadly.io).
2. Connect and trust your iPhone or iPad, then select it in Sideloadly.
3. Drag the `.ipa` into Sideloadly.
4. Sign in with your own Apple ID when prompted, then start the sideload.
5. If iOS asks, enable Developer Mode and trust the developer profile under Settings.

A free Apple ID signing profile is temporary (typically 7 days) and subject to Apple's free provisioning limits; a paid Apple Developer account generally lasts longer. Sideloading over an existing install keeps its data. No Apple ID credentials belong in this repository or in CI.

## Features

**Commitments**
- Recurring and once-off commitments, grouped by category, each with an amount and a currency.
- Pause and resume a recurring commitment; record a payment as paid, part paid or skipped per occurrence.
- Savings goals and budget rollovers.
- "Due this week" at the top of the list, so the next thing owed is visible without opening anything.

**Monthly account**
- A walkthrough that asks for one answer per commitment: kept, partly kept or not kept, plus an optional note.
- The account stays open until every commitment has an answer. Nothing is inferred, defaulted or skipped.
- Completing a period freezes an immutable snapshot. Later corrections are amendments with a visible history.
- Missed months stay listed as waiting for answers and can be completed later.

**Account tab**
- The current period, every missed period, the monthly review, a comparison with the previous period, past accounts, and insights.

**Plan**
- Budget versus actual, income sources and expected income, financial accounts and transfers, affordability scenarios, and a forecast with a "Coming up" screen.

**Transactions**
- A register with categories, transfers, refunds and amendments.
- CSV statement import: a Discovery Bank adapter, column mapping, a preview, and duplicate detection.
- Payment evidence: attach a photo or PDF to a recorded payment, stored on the device only and never uploaded.

**Archive**
- Encrypted backup and restore with a versioned archive format.

**Surfaces**
- Home screen widgets and Live Activities.
- Apple Watch companion: names and status only, never amounts or notes.
- Siri and Shortcuts: add an expected income by voice.
- Reminders: a due-morning reminder and a weekly digest.
- App lock with Face ID.
- A first-week setup checklist.

## Project layout

```
Sources/Account          iOS app
Sources/AccountWidgets   widget extension and Live Activities
Sources/AccountWatch     watchOS companion
Sources/AccountShare     share-extension source; no target builds it yet
Tests/AccountTests       unit tests (Swift Testing)
Tests/AccountUITests     UI tests (XCUITest)
docs/                    PRDs, contracts and policies
scripts/                 helper scripts
project.yml              the project definition, and the source of truth
```

## Docs

- [docs/PRDS/PRD-001-commitments-and-monthly-account.md](docs/PRDS/PRD-001-commitments-and-monthly-account.md) — the product PRD, with its decision register and acceptance criteria.
- [docs/RELEASE-POLICY.md](docs/RELEASE-POLICY.md) — how a merge becomes a release.
- [docs/SCHEMA-VERSION-POLICY.md](docs/SCHEMA-VERSION-POLICY.md) — how the SwiftData schema is versioned and frozen.
- [docs/ARCHIVE-FORMAT.md](docs/ARCHIVE-FORMAT.md) — the archive format.
- [docs/WIDGETS-AND-WATCH.md](docs/WIDGETS-AND-WATCH.md) — widgets, Live Activities and the Watch app.
- [AGENTS.md](AGENTS.md) — the engineering rules this repository is held to.

## Licence

Apache License 2.0. See [LICENSE](LICENSE).

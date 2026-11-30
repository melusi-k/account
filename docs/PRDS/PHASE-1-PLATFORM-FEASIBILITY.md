# Phase 1 — Apple Platform Feasibility Assessment

**Status:** Initial documentation assessment based on current Apple documentation as at 2026-11-30. Not a substitute for a build, entitlement inspection or real-device validation.
**Source of truth:** PRD-001 decisions 36–38, 41–77, 94–96 and 99; [acceptance criteria](./PHASE-1-ACCEPTANCE-CRITERIA.md); [interaction/accessibility specification](./PHASE-1-INTERACTION-ACCESSIBILITY.md).
**Purpose:** Separate documented platform capabilities from product requirements that still need implementation/device proof. Do not convert a documented API into a claim of working behaviour until tested on the agreed minimum OS and device matrix.

## 1. Current platform baseline

As at 2026-11-30, Apple's release information identifies iOS 27 and watchOS 27 as the current major release families, with 26 as the immediately preceding major family. This is a point-in-time observation, not a hard-coded deployment target. At implementation kickoff, re-check Apple's then-current public releases and record the exact Xcode SDK and minimum deployment targets.

| Product policy | Current observation | Required action |
| --- | --- | --- |
| iOS | iOS 27 is current; iOS 26 is the immediately preceding major family. | Reconfirm at implementation kickoff; select exact minimum deployment target and test on both major families. |
| watchOS | watchOS 27 is current; watchOS 26 is the immediately preceding major family. | Reconfirm independently; select exact minimum deployment target and test on supported paired Watch/iPhone combinations. |
| Xcode / SDK | Xcode 27.2 is listed by Apple in November 2026 release information. | Use the stable toolchain available at implementation kickoff; record the exact version in the build/release evidence. |

**Important:** Decision 96 defines a moving latest-plus-previous-major policy. Do not interpret the versions above as permanent product commitments.

## 2. Feature feasibility matrix

| Feature | Documented Apple capability | Product impact / limitation | Assessment |
| --- | --- | --- | --- |
| iPhone home-screen widget locked-state privacy | WidgetKit supports privacy-sensitive redaction via `privacySensitive(_:) `. For a stronger whole-widget locked-state placeholder, Apple documents enabling the Data Protection capability for the widget extension and selecting a Data Protection entitlement. `NSFileProtectionComplete` hides widget content while the device is locked; `NSFileProtectionCompleteUnlessOpen` hides it while passcode-locked. | This is the strongest documented route for the agreed neutral placeholder. The selected protection class must be verified against widget data access, refresh and supported OS behaviour. If the guarantee cannot be established, fail closed to a neutral placeholder. | **Documented capability; implementation/entitlement validation required.** |
| iPhone widget privacy setting | With privacy-sensitive content, iOS users can control whether sensitive widget data appears on the Lock Screen and Always On; users can also disable Lock Screen widget data access in Face ID & Passcode settings. WidgetKit can render configured placeholder/redacted content. | Respect user-selected redaction. Do not try to override a user privacy setting. | **Documented capability; design and device validation required.** |
| Widget locked-state actions | WidgetKit buttons/toggles can perform app actions. On a locked device, buttons/toggles are inactive and the system does not perform the action unless the person authenticates and unlocks. | Widget quick actions must handle locked-state inactivity and refresh authoritative state after unlock. A widget cannot promise that an action executes while locked. | **Documented platform behaviour; acceptance testing required.** |
| Apple Watch app privacy | watchOS supports privacy-sensitive views and redaction in the Always On state. Apple documents `privacySensitive()` and the `redactionReasons` environment for obscuring sensitive information while the app is in Always On. | This documents Always On redaction, not a universal app-controlled neutral screen whenever the watch is locked. The app must not claim a stronger locked-state guarantee unless an implementation/device test proves the platform exposes it. | **Partial capability documented; locked-state guarantee remains unverified.** |
| Watch complications / Smart Stack | WidgetKit supports privacy-sensitive content and custom redaction. Apple Watch users control whether sensitive complication content is hidden during Always On, including Hide Sensitive Complications settings. | The app marks relevant content privacy-sensitive and supplies a safe redacted presentation. The user/system controls whether the redaction is displayed. | **Documented capability; validate complication and Smart Stack separately.** |
| Watch complication refresh | watchOS schedules background refreshes under system budgets. Apple's current WatchKit documentation describes a limited budget (approximately four refresh tasks per hour for an app with a complication on the active face, shared across complications); the system may delay requests. | Decision 56 is correctly phrased as change-triggered requests with periodic fallback, not immediate refresh. Display cached/stale state clearly. | **Documented constraint; actual freshness is opportunistic.** |
| iPhone Live Activity duration | ActivityKit allows an activity to remain active for up to eight hours. After that, the system ends it and removes it from Dynamic Island; it may remain on the Lock Screen for up to four additional hours unless dismissed earlier or a custom dismissal policy applies. | Decision 66's eight-hour active cap is accurate. The owner selected a 15-minute Lock Screen dismissal window after completion (Decision 100); confirm the exact ActivityKit API and minimum-OS support, including Dynamic Island removal on ending. | **Documented capability/limit; 15-minute product policy accepted, API and device validation required.** |
| Live Activity privacy | Apple's HIG advises avoiding sensitive information and showing an innocuous summary for sensitive content. | Period label, account status and progress count are the approved limited payload. Locked/Always-On rendering is still subject to iOS; do not promise app-forced redaction. | **Aligned with Apple guidance; device validation required.** |
| Live Activity availability and errors | ActivityKit exposes runtime availability/authorization state and update streams. Starting an activity can fail due to platform availability, system limits or errors; apps must handle failures. | Monthly accounting cannot depend on Live Activity creation/update. Settings must explain disabled/unavailable states and the in-app workflow must remain complete. | **Documented capability; failure-state implementation required.** |
| Local notification permission | UserNotifications requires authorization for alerts/sounds/badges. Apple recommends requesting permission in context and checking current notification settings before scheduling. The first request prompts the user; subsequent requests do not repeatedly prompt. | The accepted affirmative in-app explanation before the system prompt aligns with Apple's contextual-permission guidance. Check current authorization before each scheduling decision; user can change settings later. | **Documented capability; permission/rescheduling tests required.** |
| App switcher privacy screen | iOS app lifecycle provides background/scene transitions where the app can obscure its own content. Exact snapshot timing and behaviour must be validated in the app's scene architecture. | Treat the neutral snapshot as app-enforced, but verify that the privacy view is installed before the system captures the app-switcher snapshot on all supported configurations. | **Implementation validation required; no claim of success yet.** |
| VoiceOver / accessibility semantics | SwiftUI provides built-in accessibility for common controls and modifiers for labels, values, hints and custom actions. | Standard controls reduce custom accessibility work but do not remove the need to inspect focus order, dynamic announcements, custom controls and every primary flow. | **Documented capability; accessibility audit required.** |
| Touch target sizing | Apple's HIG recommends a 44 × 44 pt default target on iOS and watchOS, with 28 × 28 pt minimum guidance. | Use 44 × 44 pt as the design target. Any smaller control needs a documented platform-appropriate reason and adequate spacing/hit area. | **Documented design guidance; design audit required.** |
| Safe areas / Dynamic Island | Apple's layout guidance says safe areas prevent content from being obscured by hardware and system UI, including Dynamic Island. | Use safe-area-aware layouts; test all supported device families and system overlays. | **Documented design guidance; device layout validation required.** |

## 3. Decisions and follow-up requirements

### 3.1 Widget privacy

- Enable WidgetKit Data Protection for the widget extension and select the protection entitlement only after verifying the exact supported configuration.
- Prefer a protection class that enforces the required locked-device placeholder. Test the widget before first unlock after reboot, after first unlock, after re-locking, and when the user changes Lock Screen widget privacy settings.
- Test the widget extension's ability to read its data under the chosen protection class and the effect on refresh.
- Mark sensitive content with privacy APIs and provide a neutral redacted view as a second, system-respecting layer.
- Verify the widget does not expose names/status in any locked state where the agreed app-enforced guarantee is expected.
- Widget quick actions are inactive while locked until the person authenticates/unlocks; do not treat an unexecuted action as successful.

### 3.2 Apple Watch privacy and refresh

- Use privacy-sensitive redaction for Always On in the Watch app and complications.
- Test Watch app foreground, inactive/Always On, wrist-down, locked, and Smart Stack states on real supported devices.
- Treat a neutral placeholder while the Watch is locked as unverified until demonstrated on supported watchOS versions. If watchOS does not provide a reliable control, document the limitation and do not claim app-enforced lock redaction.
- Keep cache freshness visible. Automatic and manual refresh are requests subject to system scheduling, not a guarantee of immediate synchronisation.
- Test disconnection, reconnection, failed refresh, stale cache, and data changed on iPhone while Watch is offline.

### 3.3 Live Activities

- Request the Live Activity only when the user begins a monthly-accounting session, after checking runtime availability and the saved in-app preference.
- Handle start/update/end failures and reconcile system state on next app launch; do not assume the process remains alive.
- Keep the payload to period label, status and progress count.
- End promptly after completion and when the user disables the feature.
- A completed or ended activity can remain on the Lock Screen for up to four hours under the default dismissal policy. Decision 100 resolves the product choice: use a 15-minute post-completion Lock Screen dismissal window. Validate the ActivityKit dismissal-date API and observed timing on every selected minimum OS version and real-device configuration; do not assume the default four-hour retention.
- Respect user dismissal. Explicit re-enablement during an active session is the accepted exception; test this separately from ordinary system expiry.
- The eight-hour active limit and up-to-four-hour Lock Screen retention are separate lifecycle facts; acceptance tests must distinguish them.

### 3.4 Notifications

- Request permission only after the user's explicit affirmative confirmation in account.
- Query current authorization before scheduling or rescheduling; do not assume the original response remains unchanged.
- Test authorized, denied, provisional/quiet if ever supported, notification settings changed externally, and app reinstallation scenarios.
- Do not add an in-app reminder fallback contrary to Decision 26.

### 3.5 Minimum OS and device test matrix

At implementation kickoff, confirm the exact minimum versions and test at least:

| Platform | Minimum major family | Current major family | Required device evidence |
| --- | --- | --- | --- |
| iOS | 26 | 27 | Supported iPhone with Dynamic Island and without Dynamic Island where included in the support matrix; locked/unlocked, reboot-before-first-unlock, widget privacy settings, Live Activities, notifications, app switcher. |
| watchOS | 26 | 27 | Supported paired Apple Watch; Always On supported and unsupported models, Hide Sensitive Complications on/off, Watch app lock/foreground states, complication, Smart Stack, offline cache and refresh. |

The exact hardware matrix is not fixed by this document; it must follow the selected deployment targets and available test devices.

## 4. Open platform/product questions

These are not silently decided here:

1. **Live Activity dismissal after completion:** owner selected a 15-minute Lock Screen dismissal window (Decision 100). Confirm the ActivityKit dismissal-date API and observed timing on each supported minimum OS version; Apple removes the Dynamic Island presentation when the activity ends, while the default Lock Screen retention may be up to four hours.
2. **Watch app locked-state privacy:** can the required neutral presentation be enforced on every supported Watch model/state, or is the supported guarantee limited to Always On redaction?
3. **Widget data protection:** which entitlement class can be used while preserving the required data access, update behaviour and privacy guarantee on the minimum iOS version?
4. **Watch refresh expectations:** what stale-data threshold and copy should be used when system scheduling delays refresh?
5. **Exact OS/hardware support:** which iPhone and Watch models are included in the initial release test matrix?

## 5. Evidence and references

All references below are Apple primary documentation. Re-check them at implementation kickoff because platform APIs and supported OS versions can change.

1. [Creating a Widget Extension — privacy-sensitive content and Data Protection capability](https://developer.apple.com/documentation/WidgetKit/Creating-a-Widget-Extension)
2. [Apple Platform Security — WidgetKit security](https://support.apple.com/guide/security/welcome/web)
3. [Adding interactivity to widgets and Live Activities](https://developer.apple.com/documentation/widgetkit/adding-interactivity-to-widgets-and-live-activities)
4. [Designing your app for the Always On state](https://developer.apple.com/documentation/watchos-apps/designing-your-app-for-the-always-on-state/)
5. [Live Activities — Human Interface Guidelines](https://developer.apple.com/design/human-interface-guidelines/live-activities)
6. [Displaying live data with Live Activities](https://developer.apple.com/documentation/activitykit/displaying-live-data-with-live-activities)
7. [Asking permission to use notifications](https://developer.apple.com/documentation/usernotifications/asking-permission-to-use-notifications)
8. [Accessibility — Human Interface Guidelines](https://developer.apple.com/design/human-interface-guidelines/accessibility)
9. [Buttons — Human Interface Guidelines](https://developer.apple.com/design/human-interface-guidelines/buttons)
10. [Layout — Human Interface Guidelines](https://developer.apple.com/design/human-interface-guidelines/layout)
11. [Apple security releases](https://support.apple.com/en-us/100100)
12. [Apple Developer releases](https://developer.apple.com/news/releases/)

**Approval state:** Initial evidence-based assessment only. It does not close platform feasibility, prove app implementation or authorise implementation. Decision 100 records the accepted 15-minute Live Activity dismissal policy; API and real-device validation remain open.

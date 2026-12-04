# Widgets, Live Activities and Watch (BL-11, BL-12, BL-13)

## Data sharing

The app publishes a names-and-status snapshot (`SharedAccountSnapshot`) to the App Group
container `group.com.melusi.account` on every relevant change (session begin, answers,
completion). The widget extension and the Watch read only that snapshot. The Watch receives it
over WatchConnectivity (`transferUserInfo` plus application context) and caches its latest copy
on the watch; its refresh button asks the iPhone to republish.

**Privacy contract:** the snapshot carries period label, in-progress flag, progress counts and
per-commitment name + answered flag only. No amounts, no notes, no currency. A unit test
(`snapshotCarriesNamesAndStatusOnly`) fails if any such field ever appears in the encoded form.

## Entitlement and signing

The App Group entitlement is declared for the app and the widget extension
(`Config/Account.entitlements`, `Config/AccountWidgets.entitlements`).

**Unverified:** extension and App Group signing on a personal Apple ID (Sideloadly free
provisioning). If the group container is unavailable at runtime, `SharedSnapshotStore` reports
unavailable and the widgets show a neutral placeholder ("Open account to see this month's
progress here."); the Watch shows "No account yet" until a snapshot arrives. The app itself
never depends on the group container, so this limit cannot break the pilot build.

## Live Activities

Policy lives in `LiveActivityController` (pure, unit-tested); ActivityKit is isolated in
`AccountLiveActivity.swift` (attributes, driver, coordinator). The Lock Screen and Dynamic
Island presentation is `AccountLiveActivityWidget` in the widget extension. Behaviour:
Decisions 60-77, 95, 100 as implemented and tested in `LiveActivityControllerTests`.

`NSSupportsLiveActivities` is set on the app target. Live Activities need no App Group (the
app starts and updates them directly), so they work even when the group container does not.

## Platform validation still required

- Locked-state and reboot-before-first-unlock widget behaviour (AC-038): the snapshot file
  inherits the default data-protection class; exact locked presentation is not device-verified.
- Live Activity dismissal API behaviour on real devices (AC-040, AC-054).
- Watch pairing, connectivity and Always-On redaction on real hardware (AC-039, AC-042,
  AC-053, AC-057-AC-060). The watch UI marks itself `.privacySensitive()` so system redaction
  applies in Always-On and locked states.
- Personal-team signing of the extension and Watch targets (see above).

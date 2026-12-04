# Archive format and restore (BL-09a, BL-09b logic)

Owner-accepted automated evidence only. Nothing here has been run on a device.

## File format v1

- Canonical JSON: sorted keys, dates as seconds since the 2001 reference date (exact Double).
- Top level: `format` ("account-archive"), `formatVersion` (1), `payloadSHA256`, `payload`.
- `payload`: settings plus every record type (categories, commitments, pause intervals, working
  accounts and entries, completed snapshots and entries, amendment events). Exchange-rate
  snapshots are inside each completed entry's `conversionEvidenceJSON`.
- Settings carried: accounting day, primary currency, reminder preferences, list grouping and
  sort. Not carried: app lock and first-launch state (device state).
- Decode order: format, version (a newer version is refused by name), checksum, then
  referential integrity. Any failure stops before the store is touched.

## Encryption (optional, explicit)

- AES-GCM seals the archive with a random data key.
- The data key is wrapped by a PBKDF2-HMAC-SHA256 key from the passphrase (600,000 iterations)
  and, if requested, by a generated recovery key (160 bits, base32 in groups of four).
- A lost passphrase with no recovery key means the backup cannot be opened. The app must say so
  where the passphrase is chosen.
- A plain archive is only written when the caller asks for `.none`. An iCloud-style store
  refuses it (`encryptionRequired`).

## Restore

- Replace: the store is made equal to the archive (update, insert, delete) and saved once. A
  failure rolls back. A safety backup callback runs after the archive is opened and checked and
  before any change; if it throws, nothing changes. Settings are overwritten.
- Merge (settings: local wins by default; `fillUnset` and `useImported` are explicit choices): keep both sides. Same ID and same content is skipped. Same ID and different content is
  a conflict, resolved per item (default keep local). An archive working account or completed
  version that covers a period version already held locally under another ID is skipped, with
  everything that hangs off it. Settings are only filled where not set locally. A preview
  reports all of this without changing anything.

- Similar names: a category or commitment with a different ID but the same name (case, spacing
  and accents ignored) is listed in the preview. It is imported as a separate record unless the
  caller chooses `skipImported`, which also skips what hangs off it. It never replaces a local
  record on name alone.
- Replace refuses to run without a safety-backup callback (`safetyBackupRequired`).

## Automatic backup policy (Decision 93)

- Opt-in. A change sets `pendingChanges`; changes coalesce. At most one successful automatic
  backup in any rolling 24 hours. A failure never consumes that limit; the next attempt waits 15
  minutes (no tight retry loop).
- A run whose content matches the last successful backup (creation time ignored) writes nothing.
- The candidate is written under a hidden temporary name, opened again exactly as a restore
  would, compared with what was exported, and only then renamed into place. Any failure removes
  the candidate and leaves every earlier backup and all local data untouched.
- Retention: the latest snapshot of each of the seven most recent days that have one, plus the
  latest snapshot of each of the four most recent completed ISO weeks (ISO week-year, so
  30 December 2025 and 2 January 2026 share 2026-W01). One physical copy can hold both roles.
  Retention runs only after a successful backup.

## Backup store

- A folder of `account-backup-yyyyMMdd-HHmmss.accountarchive` files (UTC), written atomically,
  never overwritten, listed newest first, pruned to the newest N.
- The iCloud location is `<ubiquity container>/Documents/Backups`. It returns nil when iCloud
  Drive is off or the build has no iCloud entitlement. A sideloaded build normally has none, so
  the in-app flow must also offer saving and opening a file through the Files app.

## Acceptance mapping

AC-032 to AC-034 are covered by `ArchiveAutomaticBackupTests`, AC-035 to AC-037 by `ArchiveRestoreTests` and `ArchiveTests`. The background-task wiring that calls the runner (change tracking, passphrase storage, scheduling) is not part of this change. The Settings screens
(S5-B2) are not part of this change.

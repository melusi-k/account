# Statement import: privacy, source lifecycle and file limits (Stage 0, #214)

Status: specification plus repository evidence. No production import code, no provenance record and
no performance profile exist yet, so every criterion that depends on them is marked open below
rather than ticked. This document does not claim that statement import is safe to build.

Base audited: `main` at `40004b1ac87c21f392b0c517313039d30b7ad47c`. The two questions the first draft left open were settled on 16 December, and not in the same way: the source lifecycle is the owner's decision, and the fingerprint retention was applied on this document's recommendation with the owner invited to reverse it. §9 records which is which, and the sections below are written to both.

Scope: statement-format import (#210, #211). The generic CSV pipeline contract is
`docs/FIN-17-CSV-CONTRACT.md` on #216, and it defers statement-specific source lifecycle, provenance
retention and limits to #214. This document is that answer, and it does not fork the CSV contract.

## 1. Acceptance criteria status

| AC | Status | Answered in | What is missing |
| --- | --- | --- | --- |
| Data-flow inventory covers every processing, storage and logging boundary | Specified | §3 | Nothing for the boundaries that exist today; import rows are marked not built |
| Source deletion gated on verified durable commit, recoverable if deletion fails | Specified and decided, not built | §4.2 | No gate code. The gate covers only a temporary the app was handed, because the app keeps no copy and never deletes the user's own file (decided 16 December) |
| Cancellation, parse failure, validation failure, rollback and retry specified and tested where feasible | Specified; commit rollback proven elsewhere | §4.1, §4.3 | Cancellation and retry tests need the preview model from #217; the rollback proof is #218's |
| Sensitive import values and provenance identifiers kept out of logs, analytics and diagnostics | Specified; current tree audited clean | §5 | The enforcement seam (typed log events) does not exist, and there is no import code yet to redact |
| Provenance access, retention and deletion documented | Specified | §6 | The entity set does not exist in schema V10 and needs an additive V11. Retention is applied on analysis, not an owner decision (§9) |
| Limits from recorded synthetic profiles, or explicitly unset | Unset, deliberately | §7 | No profile exists; the profile plan and the safety mechanism are specified |
| Findings linked to #211, no unsupported claims | Done | §8, §9 | None |

## 2. What already exists, with evidence

These are the only parts of the lifecycle the repository can support today.

- Security-scoped access precedent: `Sources/Account/ArchiveSettingsViews.swift:109-112` takes
  `startAccessingSecurityScopedResource()`, keeps the result in `accessed`, and stops access in a
  `defer` only when access was granted. The restore flow then reads the whole file into memory at
  `:114` (`Data(contentsOf: url)`). It has no cancellation, no retry and no disposal step.
- No statement import code: `rg -i 'statement|provenance' Sources` returns three hits, all prose
  comments and a local SQLite `statement` variable in `StoreDiagnostics`. No parser, no mapping, no
  preview, no provenance.
- One logging call site in the whole app: `StoreDiagnostics.swift:17` creates a `Logger`, and `:167`
  writes the store recovery report at `.fault` with `privacy: .public`. The report contains store
  paths, byte sizes, modification times, the schema digest and the entity hashes. It contains no
  statement data, because no statement data exists.
- No analytics or crash reporting dependency: `project.yml` declares no package dependencies, and
  the app targets depend only on its own widget and watch targets.
- One network path in `Sources`: `URLSession` appears only in `FrankfurterRateProvider.swift`
  (exchange rates). Nothing else in the app talks to a network.
- SHA-256 is already available and used: `ArchiveCodec.swift:67` (`checksum(of:)`) and `:326`
  (`hex`). It hashes an encoded archive payload, not file bytes, so it is a pattern to reuse and not
  the fingerprint implementation.
- No provenance entity: the V10 model list at `AccountModels.swift:1650-1679` has 21 entities and
  none of them records a source statement, fingerprint, locator or import batch.
- The shared widget snapshot carries names and status only, never amounts or notes
  (`SharedSnapshot.swift:5`), which is a boundary provenance must stay out of.
- No file-protection or backup-exclusion policy is set anywhere: `rg isExcludedFromBackup` and
  `rg FileProtection` return nothing.

## 3. Data-flow inventory (AC-1)

Every boundary the selected file and its contents cross, whether it exists today or is proposed.
"Not built" means nothing in the repository implements it yet.

| # | Boundary | Where the data is | What is present | Lifetime | Disposal rule | Exists |
| --- | --- | --- | --- | --- | --- | --- |
| 1 | Document picker and the file provider | System UI, outside the app | The user's original file, untouched | User controlled | None by the app: it never copies the file and never deletes it | Yes, for backup restore (`ArchiveSettingsViews:63`) |
| 2 | Security-scoped URL handle | Process memory | Read access to the original | One read | `stopAccessingSecurityScopedResource()` in a `defer`; never persisted; no bookmark | Yes |
| 3 | File bytes during parse | Process memory | Raw statement bytes, hashed and parsed in the same pass | Parse only | Released on every exit path, including cancel and termination. No copy is written | No |
| 4 | System temporary | App sandbox `tmp`, only when a provider hands the app a copy instead of open-in-place access | A second copy of the statement | Until the flow ends | Deleted and verified on every exit path, plus a launch sweep that removes any survivor | No |
| 5 | Parse draft | Process memory | Rows, raw cell values, locators, validation messages | Active preview session | Discarded on dismiss, commit or failure; never persisted; not resumable after termination | No |
| 6 | Preview and review UI | SwiftUI state, on screen | Row values the user is reviewing | While the screen is open | Nothing to dispose; screenshots only from synthetic fixtures | No |
| 7 | Confirmed write set | Process memory, immutable | The rows the user confirmed | Commit only | Released after commit returns | No |
| 8 | Store commit | Application Support SQLite plus WAL | Transactions, provenance, amendment records | Durable | User delete, subject to the amendment rules | Partly: transactions and amendments exist, provenance does not |
| 9 | Provenance record | Store | Fingerprint, locator, parser version, original and corrected values | While its transactions exist (§6) | Deleted with the last transaction of the batch | No |

| 10 | Store diagnostics report | `os.Logger` at `.fault`, plus on-screen text | Paths, sizes, schema digest, entity hashes | Log retention set by the system | Not applicable to import data, which it must never carry | Yes (`StoreDiagnostics:167`) |
| 11 | Store export bundle | Documents, a zip | The whole store, including provenance once it exists | Until the user moves or deletes it | User action only; never uploaded automatically | Yes (`StoreDiagnostics.exportStore`) |
| 12 | App group shared snapshot | `group.com.melusi.account` | Commitment names and answered state | Refreshed per answer | Provenance must never enter it | Yes (`SharedSnapshot`) |
| 13 | Widget, Live Activity, Watch | Derived from the snapshot | Names and status | As above | As above | Yes |
| 14 | iCloud device backup | Apple-managed device backup | The app container, including the store and therefore the provenance record, the only durable trace of a statement | Apple's retention | Outside app control; no exclusion flag is set today | Yes, implicitly |
| 15 | Crash reports | Apple, only if the user opts in | Whatever a crash string contains | Apple's retention | No values in `fatalError` or assertion strings | Yes, implicitly |
| 16 | CI artefacts, logs and screenshots | GitHub Actions | Synthetic fixtures only | Workflow retention | No real statement, ever | Yes |

The provenance record is the only durable trace of a statement that survives the flow, which is why
§6 is a privacy control and not bookkeeping.

Flow, in order, with the two failure exits:

```
user picks file
  -> [1] provider hands a security-scoped URL
  -> [2] access granted?  --no--> accessDenied: report, nothing read
  -> [3] bytes read under a documented limit
  -> [5] parse draft in memory      --parse failure--> zero writes, file untouched
  -> [6] preview and review         --cancel--------> zero writes, file untouched
  -> [7] confirmed write set        --validation----> zero writes, file untouched
  -> [8] one commit: transactions + provenance + amendments   [write boundary: #212/#218]
         --failure--> context.rollback(), zero writes, file untouched
  -> read back in a fresh context (durable verification)
  -> [9] provenance durable, discard state recorded
  -> delete any system temporary the app was handed [4], and verify it is gone
  -> the user's file stays where it is: the app never held a copy to delete
  -> [12] shared snapshot refresh (names and status only)
```

The rule that governs the whole table: the app keeps no copy of the statement. The source is read
once, hashed and parsed in that one pass, and nothing of it survives except the transactions,
commitments and accounts the user confirmed, and the minimum provenance in §6.

## 4. Source lifecycle (AC-2 and AC-3)

### 4.1 States

| State | Entered by | Durable effect | What the app holds | Retry | Evidence |
| --- | --- | --- | --- | --- | --- |
| `picked` | Picker returns a URL | None | A URL handle | Yes | Not built |
| `accessDenied` | Access not granted | None | Nothing | Yes, pick again | Pattern at `ArchiveSettingsViews:109` |
| `reading` | Access granted | None | Bytes in memory, hashed and parsed in one pass; a system temporary only if the provider handed one over | Yes | Not built |
| `readRefused` | Byte or row limit exceeded | None | Nothing, and any temporary is already deleted | Yes, with a smaller file | Not built; limits unset (§7) |
| `parseFailed` | Parser throws | None | Nothing | Yes, the file picked again | Not built |
| `draftReady` | Parse completes | None | The draft, in memory only | Yes | Not built |
| `reviewing` | User edits rows and mappings | None | The draft, in memory only | Yes | Not built |
| `cancelled` | User cancels at any point above | None | Nothing, and any temporary is deleted | Yes, the file picked again | Test target named, not written (§4.3) |
| `commitRefused` | Validation rejects a confirmed row | None | The draft, in memory only | Yes, after correction | Per-row validator exists (`TransactionManagement.validate`) |
| `committing` | User confirms | In flight | The draft, in memory only | Not during commit | Not built |
| `commitFailed` | Any write throws | None, after `context.rollback()` | Nothing, draft discarded | Yes, the file picked again | Proven for a statement-shaped batch by #218 |
| `committedUnverified` | Commit returned without throwing | Possibly durable | Nothing | Verification retried | Not built |
| `committedDurable` | Fresh-context read-back finds the batch, its rows and its provenance | Durable | Nothing | Not applicable | Method from #218 |
| `temporaryDiscardFailed` | A system temporary could not be deleted | Durable batch, discard recorded as not done | A system temporary in the app's own container | Discard retried at next launch | Not built |
| `closed` | Commit verified and no app-owned temporary remains | Durable batch | Nothing | Not applicable | Not built |

Rules that hold across the table:

1. Nothing before `committedDurable` may write to the store. The commit is one boundary, and its
   atomicity is #212/#218's evidence, not this document's.
2. `cancelled`, `parseFailed`, `readRefused` and `commitFailed` all leave the user's file untouched
   and leave zero rows. None of them may report success.
3. Retry always re-reads the original. No draft, no temporary, no partial write set and no
   security-scoped bookmark is persisted, so a retry after app termination is a fresh pick of the same
   file and there is nothing to resume. Bookmarks are refused deliberately: a stored bookmark is a
   retained locator for a bank statement, which §5 forbids, and the decided behaviour is that the app
   keeps no copy.
4. App termination mid-commit leaves either the whole batch or none of it, because the commit is one
   store transaction. On relaunch the app may not report a batch it cannot read back, which is why
   `committedDurable` is a separate state from `committing`.
5. Verification is a read-back through a fresh `ModelContext`, not the absence of a thrown error.
   #218's tests already do this for the failure case; the success case needs the same read-back.
6. The user's file is never deleted by the app in any state. Only a temporary the app itself was
   handed may be deleted, and that deletion is verified. The app cannot delete a file it never owned,
   so AC-2 is satisfied by the durable-commit verification plus the discard of app-owned temporaries,
   not by deleting the user's statement.

### 4.2 Deletion gate (AC-2): verified durable commit, then the discard of an app-owned temporary

Decided by the owner on 16 December: the app reviews the statement once, creates the transactions,
commitments and accounts on confirmation, and never keeps a copy. The gate is therefore about a
copy the app may have been handed, not about the user's file.

In this order:

1. Commit transactions, provenance and any amendment records in one boundary.
2. Read back through a fresh `ModelContext`: the batch record exists, its row count matches the
   confirmed write set, and every transaction and provenance row is present.
3. Only then mark the batch `committedDurable`.
4. Delete any system temporary the app was handed, and verify it is gone. Record the batch as
   `closed`, or as `temporaryDiscardFailed` if it is still there.

If step 2 fails the batch is not durable: report failure, keep nothing, and the user's file is
untouched and available for a fresh attempt.

If step 4 fails the import stays committed. The transactions are valid and a temporary in the app's
own container is a file iOS purges anyway; the batch records `temporaryDiscardFailed`, the discard is
retried at next launch, and a launch sweep removes any survivor before the import history is shown.
That is the recoverable failure path AC-2 asks for.

Stated plainly, because it differs from what #211 first recorded: the app cannot delete a file it
never owned. The user's statement stays where they keep it, and that is the decided behaviour rather
than a limitation to work around. Deleting the user's own file would also need write access through a
security-scoped URL, which providers are not obliged to grant, so a gate built on it could not be
tested honestly.

What survives from #211's decision: the app keeps no copy, retains no draft, no bookmark and no parse
artefact beyond the records the user confirmed, and retains only the minimum provenance in §6. One
consequence is worth naming: the fingerprint is computed in the same pass that parses the file,
because there is no second read and no retained bytes to hash later. A retry recomputes it from the
file the user picks again, which is also why a byte-changed file is a review candidate rather than an
exact re-import.

### 4.3 What can be tested, and where

- Proven elsewhere: `Tests/AccountTests/StatementImportBatchAtomicityTests.swift` on #218. Its two
  AC-2 tests are "an injected mid-batch failure after a movement, its amendment and its provenance
  leaves zero of all three" and "a row the rules refuse writes nothing and names the rule it broke".
  Its AC-3 tests cover a context that already holds unsaved edits. Those are reported by that work
  and not re-run here.
- Not written, and cheap once the seams exist: cancellation at `draftReady` creates zero rows and
  leaves the user's file untouched; retry after `commitFailed` produces exactly one committed batch;
  the gate refuses to mark a batch durable when the read-back finds nothing; a temporary that cannot
  be deleted records `temporaryDiscardFailed` and leaves the batch committed; and no app-owned copy
  exists after commit or cancel.
- The seams those tests need do not exist: a preview model (from #217) and a small `SourceCopies`
  protocol with a fake for the file-system calls. Both are unit-testable in the existing in-memory
  container pattern.

## 5. Logging, analytics and diagnostics (AC-4)

Never in a log, an analytics event, a diagnostic report, a support bundle or a CI artefact:

- file bytes, row values, descriptions, amounts, balances, statement period, account names or numbers;
- the file fingerprint, in any form, including a prefix;
- the row or page locator;
- the file name or path;
- the batch identifier, which joins to store rows.

Allowed in a log line: the event name, counts, a byte-size band, elapsed milliseconds, a status
enum, an error code and the parser or adapter version.

Why the identifiers are excluded rather than hashed or truncated: the fingerprint is a stable
pseudonymous identifier for one bank statement, so it links every import of that file; the locator
maps to a row; the batch identifier joins to the store. None of them can be redacted after the fact,
and none of them help a support case.

Enforcement seam, not built: one `ImportLogEvent` enum whose cases carry counts and statuses only, so
a draft row cannot reach a log call. A test asserts the rendered string of every case against a
whitelist and asserts that no case accepts a free-form string from the draft. That is the cheap way
to keep this rule honest once import code exists, and it is why the rule is specified now.

Current tree: one log call site (`StoreDiagnostics:167`, `privacy: .public`), no analytics SDK, no
crash SDK, and one network path (Frankfurter). There is nothing in the app today that could carry
statement content. The risk arrives with the import code.

The one disclosure path that already exists: `StoreDiagnostics.exportStore` writes the whole store,
including its WAL and a `diagnostics.txt`, to a zip in Documents on user action. Once provenance
exists, that zip contains fingerprints and locators. Rules: user initiated only, never uploaded
automatically, and the recovery screen must say that the zip is a full copy of the user's data.

Widget, Live Activity and Watch: the shared snapshot carries names and status only
(`SharedSnapshot.swift:5`). Provenance, fingerprints and locators must never be added to it, and the
snapshot refresh after an import carries nothing about the import.

## 6. Provenance: access, retention and deletion (AC-5)

The record set does not exist. V10 lists 21 entities (`AccountModels.swift:1650-1679`) and none of
them can hold a source statement, fingerprint or locator, and the CSV contract forbids adding import
fields to `TransactionRecord` or editing frozen schema copies. So this section specifies an additive
version, V11, with a migration stage, following `docs/SCHEMA-VERSION-POLICY.md`.

Fields, as the minimum that satisfies #211's approved identity rule (account + fingerprint +
locator) and the "previously imported" review:

- `StatementImportRecord`: id, financial account id, fingerprint (SHA-256 hex of the original file
  bytes), parser and adapter version, detected format, imported at, committed at, confirmed row
  count, discard state.
- `StatementImportRowRecord`: import id, transaction id, source locator (page and row), original
  extracted values, corrected values where the user changed them, correction timestamp, confidence
  where an adapter reports one, included flag.

Access: in-app only, through an import history view that does not exist yet. Never in the CSV export
(the FIN-17 contract requires export to exclude provenance), never in the widget snapshot, never in
logs, and never in the `diagnostics.txt` inside the store export.

Retention:

- A batch record lives while at least one transaction from that batch exists. Deleting the last one
  deletes the batch record and its fingerprint. A retained fingerprint whose rows are gone would
  suppress a legitimate re-import while holding sensitive data for no purpose, which is both a
  correctness bug and a privacy one.
- `StatementImportRowRecord` follows its transaction, and its locator and original values go with it.
- `TransactionAmendmentRecord` is unaffected and keeps its before/after JSON, which carries no
  fingerprint and no locator, so closed-period history stays auditable after provenance is deleted.
- No time-based expiry. Applied on this document's recommendation on 16 December: the fingerprint is
  retained while any transaction from its batch exists and deleted with the last of them, because
  expiring it earlier would silently downgrade an exact re-import to a possible duplicate. The owner
  was told it was applied this way and invited to say if he wants it the other way, and has not
  objected. It is not his decision and it stays reversible on his word.
- Identity: account plus fingerprint plus locator, exactly as #211 approved. The parser version is
  metadata and must not be part of the identity, so a parser upgrade does not make the same file look
  new. A byte-changed file and a cross-account re-import are review candidates, never suppressed.

Deletion of the source is not deletion of the provenance: the provenance is what makes the import
auditable after the file is gone, which is the point of keeping a minimum.

## 7. Limits (AC-6)

Status: unset, deliberately, and this document does not propose a number. Three reasons: there is no
parser to profile, the app has no CSV or PDF reading code at all, and simulator timings are not
device evidence for peak memory. #211 requires on-device profiling.

What must not be claimed until a profile exists: any maximum file size, page count, row count,
column count or batch size presented as supported.

What should be built before any number is chosen, and is cheap:

- one limits type with named constants and no other place a number appears;
- the byte limit checked before allocation and the row limit checked before a draft row is
  materialised, so an oversized file is refused rather than partially parsed;
- the refusal names the recoverable action ("choose a smaller file"), and creates no write.

Profile plan, executable later without new code:

- Fixtures, generated and synthetic, committed to the repository: 4, 12 and 40 columns; 1k, 5k, 20k
  and 50k rows; 100 KB, 1 MB, 5 MB and 20 MB files; field lengths 64, 256 and 1024; text PDFs of 1, 5,
  20 and 50 pages.
- Devices: the owner's iPhone 17 Pro and the oldest device the iOS 26 deployment target supports.
- Metrics: peak memory, time to first preview, commit duration and cancellation latency.
- Rule: a limit is set where peak memory stays under a stated fraction of the device budget and the
  time to first preview stays under a stated budget, with both numbers recorded beside the profile.
- Where it runs: on device first. CI can regress-check a limit afterwards; it cannot set one.

## 8. Claims

Recorded in the `claims.md` format, so each statement can be falsified.

**CLAIM 214-01, no import path can carry statement content today.** Statement: no code path in the
app reads a statement, and no log, analytics or network call site can receive statement content.
Scope: AC-4, for the tree at `40004b1`. Evidence: `rg -i 'statement|provenance' Sources` (three prose
hits), one `Logger` call site, no package dependencies in `project.yml`, `URLSession` only in
`FrankfurterRateProvider.swift`. Falsification: any logging, analytics or network call site in an
import path. Status: Verified for this commit, and it expires with the first import code.

**CLAIM 214-02, a statement-shaped batch commits all or nothing.** Statement: an injected mid-batch
failure leaves zero transactions, provenance and amendment records when read through a fresh context.
Scope: AC-3, shared with #212. Evidence: `StatementImportBatchAtomicityTests` on #218, reported by
that work and not re-run here. Falsification: any surviving row after the injected failure. Status:
Implemented-unverified from this issue.

**CLAIM 214-03, provenance is persisted with access, retention and deletion rules.** Status: Blocked.
The entity set needs V11, and no migration stage exists.

**CLAIM 214-04, file and batch limits are evidence-based.** Status: Blocked. No profile exists, and
the criterion stays open by design.

**CLAIM 214-05, the source lifecycle keeps no copy and its discard is gated on a verified durable
commit.** Statement: after an import the app holds no copy of the statement, no draft and no bookmark,
the user's file is untouched, and any system temporary is deleted and verified only after a
fresh-context read-back confirms the batch. Scope: AC-2, AC-5. Evidence: the specification in §4.2 and
the owner's source-lifecycle decision in §9; nothing is built. Falsification: any app-owned copy or bookmark surviving
the flow, or a temporary deleted before the read-back. Status: Blocked, unbuilt.

## 9. Decisions taken

Two questions were open in the first draft. They were settled differently, and the difference matters:
one is the owner's decision, and the other was applied on analysis and is his to reverse.

1. **Source lifecycle (was OPEN-1). The owner's decision, 16 December 2026.** His wording: "Account
   reviews the statement once, once confirmed by user, creates the transactions, commitments and
   accounts. Never keeps a copy." The app therefore deletes only a temporary it was handed and never
   the user's file, and the gate in §4.2 reduces to the durable-commit verification plus that discard.
2. **Fingerprint retention (was OPEN-2). Applied on analysis, 16 December 2026. Not an owner
   decision.** This document recommended retaining the fingerprint while any transaction from its
   batch exists and deleting it with the last of them, because expiry would silently downgrade an
   exact re-import to a possible duplicate. That recommendation was applied and is recorded in §6. The
   owner was told it was applied that way, in those terms, and invited to say if he wants it the other
   way. He has not objected. It stands until he changes it, and changing it takes no more than his
   word.

## 10. Related

- #210, the parent: statement import.
- #211, Stage 0 contracts and the approved decisions this document implements: fingerprint identity
  scoped to account plus file plus locator, deletion only after a durable commit, no real statement
  data in the repository. One line of #211 assumed the app could delete the user's original file;
  §4.2 records the owner's 16 December decision that replaces that reading.
- #212 and #218, the batch rollback and isolation proof, and the recommended production write
  boundary. This document does not restate it.
- #216, `docs/FIN-17-CSV-CONTRACT.md`, whose "Privacy and file lifecycle" and "File limits" sections
  defer statement lifecycle, provenance and limits here.
- #217, the mapping, normalisation and preview foundation, which owns the draft the lifecycle starts
  from.
- #92, FIN-17, the generic CSV pipeline issue.

## 11. Evidence appendix

Commands run against `main` at `40004b1ac87c21f392b0c517313039d30b7ad47c`, with their results.

```
$ rg -i 'statementimport|statement import|CSVImport|provenance' Sources Tests docs --glob '!*.md'
(no matches)

$ rg -i 'statement|provenance' -g '*.swift' Sources
FinancialAccountModels.swift:141  prose comment
BudgetModels.swift:220            prose comment
StoreDiagnostics.swift:107-115    local SQLite `statement` variable

$ rg -n 'Logger\(|os_log|NSLog|print\(' -g '*.swift' Sources
StoreDiagnostics.swift:17   private static let logger = Logger(subsystem: subsystem, category: "store")

$ rg -n 'logger.fault|privacy: .public' Sources/Account/StoreDiagnostics.swift
167:        logger.fault("\(text, privacy: .public)")

$ rg -n 'packages:|package:' project.yml
(no matches)

$ rg -c 'URLSession' -g '*.swift' Sources
Sources/Account/FrankfurterRateProvider.swift:3

$ rg -n 'startAccessingSecurityScopedResource|stopAccessingSecurityScopedResource|Data\(contentsOf: url\)|fileImporter' Sources/Account/ArchiveSettingsViews.swift
63:  .fileImporter(...)
109: let accessed = url.startAccessingSecurityScopedResource()
111: if accessed { url.stopAccessingSecurityScopedResource() }
114: restoreFile = PickedArchiveFile(data: try Data(contentsOf: url))

$ rg -n 'isExcludedFromBackup|FileProtection' -g '*.swift' Sources
(no matches)

$ rg -n 'static func checksum|func hex' Sources/Account/ArchiveCodec.swift
67:  static func checksum(of payload: ArchivePayload) throws -> String
326: static func hex<S: Sequence>(_ bytes: S) -> String where S.Element == UInt8
```

V10 entity list, `AccountModels.swift:1650-1679`: CategoryRecord, CommitmentRecord,
CommitmentPauseIntervalRecord, WorkingAccountRecord, WorkingAccountEntryRecord,
CompletedAccountSnapshotRecord, CompletedAccountEntrySnapshotRecord, AmendmentEventRecord,
FinancialCategoryRecord, IncomeSourceRecord, ExpectedIncomeEventRecord, TransactionRecord,
BudgetRecord, BudgetAllocationRecord, TransactionAmendmentRecord, FinancialAccountRecord,
ReviewExplanationRecord, CompletedReviewRecord, SavingsGoalRecord, RolloverEventRecord,
RolloverRuleRecord. No import, statement or provenance entity.

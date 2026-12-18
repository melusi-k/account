# BL-05 — History and amendment interaction contract

**Status:** Product/design refinement accepted 1 December 2026; partial BL-05 implementation is present in the repository. This contract remains the expected interaction/behaviour baseline; code presence is not proof of full verification, acceptance or Phase 1 sign-off.

**Decision of 18 December 2026:** a transaction is an append-only entry, balances are derived from the entries, and a correction is a reversing entry rather than an edit to history. See `docs/DECISION-APPEND-ONLY-TRANSACTIONS.md`. That decision governs the transaction record and new work from here; this contract still describes the amendment flow the app implements today.

**Traceability:** PRD-001 history/version behaviour; AC-010, AC-022–AC-026 and applicable AC-047–AC-048; domain model contract; BL-05 issue #12.

## 1. Authority and version states

A completed account is an immutable snapshot. Reopening it creates a separate working amendment. An unfinished amendment is never authoritative and never replaces the latest completed version.

The interface must distinguish these states in every history/list/detail context:

| State | Required label | Meaning |
| --- | --- | --- |
| Completed and latest | **Latest completed · Version N** | The authoritative completed record for this accounting period |
| Completed and prior | **Previous completed · Version N** | Immutable earlier record retained for inspection |
| Reopened but unfinished | **Amendment in progress · Version N** | A working copy; not authoritative and not yet part of completed history |

Do not use **Current** by itself for an unfinished amendment. It can be mistaken for the authoritative completed account.

When an unfinished amendment exists, the Past Accounts list should continue to identify the latest completed version as authoritative and separately surface the in-progress amendment. The completed version remains readable without presenting the working amendment as a replacement.

## 2. Reopen and resume journey

1. User opens a completed account from Past Accounts.
2. User selects **Amend**.
3. A confirmation explains that the completed version will remain unchanged and a separate working amendment will be created.
4. On confirmation, create or resume the single unfinished amendment for that version lineage; do not create duplicate working amendments from repeated taps or retries.
5. The amendment detail identifies itself as **Amendment in progress** and provides a clear way to return to the latest completed version.
6. Every saved change persists before the interface reports success.
7. Leaving or terminating the app does not complete the amendment. On return, resume the same working version with its saved changes.

Cancel leaves the completed account and any existing working amendment unchanged.

## 3. Field-level amendment history

Record each committed change as an append-only event with:
- stable event and account-version identifiers;
- field identifier and human-readable field label;
- canonical before and after values (including explicit absence where applicable);
- timestamp;
- source working-version identifier.

Examples:
- **Answer:** Not kept → Partly kept
- **Note:** No note → “Paid half, rest next week”
- **Amount:** R 1,900 → R 950 (only where that field is part of the amendable snapshot)

Do not collapse different fields into a generic “account changed” event. Do not record unsaved edits as completed amendment events. A reverted change may produce a later event; do not erase the original event from the audit trail. Presentation may group events by field or timestamp, but the underlying history remains field-level and append-only.

## 4. Complete an amendment

The unfinished amendment journey must visibly include:
1. Return to the in-progress amendment.
2. Review the changed answers/details.
3. Resolve any required unanswered items before completion.
4. Select **Complete amendment** and receive a clear confirmation/processing state.
5. Atomically create a new immutable completed snapshot/version and its field-level amendment history.
6. On success, show **Version N · Latest completed** with its completion timestamp; Version N-1 remains inspectable as a previous completed version.
7. On failure/interruption, retain the prior authoritative completed version and the recoverable unfinished amendment. A retry must not create duplicate completed versions.

The latest completed version becomes authoritative only after the new snapshot and its required history are durably committed. No partially written version may be presented as completed.

## 5. History and detail presentation

- Past Accounts shows the period and latest completed version, with completion date and amendment status where relevant.
- If an amendment is unfinished, show a separate **Amendment in progress** affordance; do not relabel the latest completed version as current.
- Read-only completed detail renders from the stored snapshot, never by resolving live commitment records.
- Completed detail states that it is shown as recorded and is not recalculated from later source edits.
- Version history lists completed versions in an unambiguous order and identifies the latest completed version.
- The amendment-history view shows field labels, before/after values and timestamps. It distinguishes completed amendment events from the current unsaved working state.

## 6. Required verification

Map implementation tests to at least these cases:
- completed snapshot remains unchanged after source commitment edit, end or deletion;
- explicit reopen creates a separate working version and cancellation is non-destructive;
- repeated reopen/resume does not create duplicate working versions;
- answer and note edits survive relaunch before completion;
- prior completed version remains authoritative while an amendment is unfinished;
- field-level events preserve before/after values, absence and timestamps;
- completion is blocked while required answers remain unanswered;
- successful amendment completion creates exactly one new immutable version and changes latest-completed authority atomically;
- failure/interruption during completion preserves the prior authoritative version and recoverable working amendment;
- retry after interruption does not duplicate completion;
- older completed versions remain inspectable and unchanged;
- completed details do not change when source commitments later change.

## 7. Boundaries and open technical work

This contract clarifies presentation and expected lifecycle behaviour; it does not settle storage transaction mechanics beyond the existing atomicity requirement. BL-01 must provide the persistence primitives. BL-04 must provide the resumable working-account flow. BL-05 owns completed snapshots, version authority and amendment history.

The existing acceptance criteria remain authoritative. If the wireframe image and this interaction contract differ, follow the approved PRD/acceptance criteria and record any unresolved conflict rather than silently changing product behaviour.

**Implementation status (reconciled 1 December 2026):** Partial implementation is present in AccountHistoryEngine, AccountHistoryStore, Past Accounts/completed-detail/amendment-history views and focused AccountHistoryTests. The store supports immutable completed snapshots and a separate reopen/amendment path. The exact implementation must still be checked against every requirement in this contract; no claim is made that all lifecycle, failure, interruption, idempotency or relaunch cases pass. PR #21 adds two context-isolation regression tests for AC-025/026; it remains open and its exact-head build-and-test and Thread Sanitizer jobs are pending. See [Phase 1 evidence tracker](./PHASE-1-ACCEPTANCE-EVIDENCE.md). No real-device acceptance or Phase 1 sign-off is claimed.

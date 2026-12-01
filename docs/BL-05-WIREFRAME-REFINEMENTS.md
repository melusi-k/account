# BL-05 — Past Accounts and amendment wireframe refinements

**Status:** Required low-fidelity design refinements — 1 December 2026  
**Purpose:** Translate the approved history/amendment interaction contract into explicit screen-level changes. This is a design specification, not implementation authorisation.

**Traceability:** PRD-001 history/version behaviour; AC-010, AC-022–AC-026 and applicable AC-047–AC-048; `docs/BL-05-HISTORY-AND-AMENDMENT-FLOW.md`; BL-05 #12.

## 1. Non-negotiable presentation rule

A period can have:
- one latest completed version, which is authoritative;
- zero or more previous completed versions, which remain immutable and inspectable;
- at most one unfinished amendment for the active version lineage, which is working state and is not authoritative.

Never label an unfinished amendment “Current”. Do not visually replace, demote or hide the latest completed version while an amendment is in progress.

## 2. Required screen refinements

### 5.1 Past Accounts list

Keep the existing period and completion summary. For a period with an amendment in progress, show two distinct rows/links:

- **Latest completed · Version N** — completion date; opens read-only snapshot detail.
- **Amendment in progress · Version N+1** — last saved date/time and a **Resume amendment** action.

The unfinished row must be visually secondary to, but not hidden behind, the latest completed record. Do not show its unsaved working values as completed totals or completed history.

For periods without an unfinished amendment, show the latest completed version and its completion date. Older completed versions remain reachable through **Version history**.

### 5.2 Completed account detail

The header must identify **Latest completed · Version N** or **Previous completed · Version N**, with its completion timestamp.

Retain the statement that this view shows the account as recorded and is not recalculated from later commitment edits. Keep this screen read-only. The **Amend** action starts the explicit confirmation flow; it does not turn this screen into an editor.

### 5.3 Reopen confirmation

The confirmation must communicate all three facts:
1. the completed version will remain unchanged and inspectable;
2. a separate working amendment will be created or the existing unfinished amendment resumed;
3. the new version will not become authoritative until the amendment is completed.

Actions: **Cancel** and **Start amendment** (or **Resume amendment** when one already exists). Cancel must leave the completed snapshot and any existing working amendment unchanged.

### 5.4 Amendment in progress

Add a distinct screen/state with the persistent header **Amendment in progress · Version N+1** and a secondary reference to **Latest completed · Version N**.

Show:
- the saved working answers/details;
- which entries have changed, with field-level before/after summaries;
- any required unanswered items that still prevent completion;
- **Save and close** / back navigation that preserves the unfinished state;
- **Complete amendment**, unavailable until all required items are answered.

Do not present the working version as a completed account. Do not show a completion timestamp before successful completion.

### 5.5 Amendment history

Each event row names the changed field and shows its prior value, new value and timestamp. Examples:

- **Answer:** Not kept → Partly kept
- **Note:** No note → “Paid half, rest next week”

Only include other fields (for example, an amount) when that field is explicitly part of the amendable account snapshot. Do not imply that editing a live source commitment changes a completed snapshot. Distinguish committed amendment events from edits that have not yet been saved. Events are append-only; a later reversal is a new event, not deletion of the earlier event.

### 5.6 Complete amendment and success

The completion action must make clear that it creates a new completed version. If a confirmation step is used, it must identify the version being completed and explain that it becomes the latest completed record after the save succeeds.

After successful atomic completion, show:

- **Latest completed · Version N+1**
- completion timestamp;
- a link to inspect the new immutable snapshot;
- Version N as **Previous completed · Version N** in version history.

If completion fails or the app is interrupted, return to/recover **Amendment in progress · Version N+1**. Keep Version N as latest completed. A retry must not create a duplicate completed version.

## 3. Screen-state coverage to add to the wireframe set

The existing image is low-fidelity and currently does not depict every required state. Add or redraw the following panels in the next wireframe revision:

| Panel | Required state |
| --- | --- |
| 5.1a | Past Accounts period with latest completed Version N and separate in-progress amendment N+1 |
| 5.2a | Read-only completed detail labelled latest/previous completed |
| 5.3a | Reopen confirmation, including create-versus-resume wording |
| 5.4a | Amendment in progress with changed fields, unanswered items and Complete amendment action |
| 5.5a | Field-level amendment history with before/after values and timestamps |
| 5.6a | Successful completion showing the new latest completed version |
| 5.6b | Recoverable failure/interruption state retaining the unfinished amendment and prior authority |

Panel suffixes are design references, not new product navigation routes. The final screen numbering can be normalised when the image is redrawn; preserve clear traceability to these states.

## 4. Acceptance and implementation evidence

The design must make the AC-025 journey understandable end to end: reopen → edit → leave unfinished → resume → review → complete → inspect the new completed version.

BL-05 implementation tests must additionally prove:
- no more than one unfinished amendment per version lineage;
- repeated start/resume actions are idempotent;
- completion is blocked while required answers remain unanswered;
- the new snapshot and amendment events commit atomically;
- failed/interrupted completion leaves the previous completed version authoritative;
- retry does not duplicate a completed version;
- completed snapshots remain independent of subsequent source commitment edits, ending or deletion;
- saved answer/note changes survive relaunch before completion;
- previous completed versions remain inspectable and unchanged.

## 5. Boundaries

This refinement does not change the approved acceptance criteria, decide any new accounting policy, authorise feature implementation, or claim that the existing PNG has been redrawn. The PNG remains the current visual baseline until a revised image is committed. If a visual detail conflicts with PRD-001 or the acceptance matrix, the approved product requirement takes precedence.

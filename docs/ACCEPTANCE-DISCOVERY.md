# Acceptance Discovery and Baseline Evolution

**Status:** Adopted in main via merged PR [#23](https://github.com/melusi-k/account/pull/23); ongoing operation follows the discovery and approval rules below.
**Applies to:** Phase 1 acceptance baseline and later product stages.
**Current approved baseline:** 62 scenarios, approved 30 November 2026.
**Product principle:** Accountability without judgement.

## 1. Purpose

The acceptance matrix is a living product-quality instrument, not a fixed ceiling and not an unrestricted feature wishlist. Implementation, real-device use, accessibility review, support feedback and user research can reveal behaviours that were not visible when the original scenarios were written.

This policy lets the product learn while preserving a reliable record of what was originally approved, what changed, why it changed and what evidence supports delivery.

## 2. Preserve the original baseline

1. The original 62 approved scenarios are **Baseline v1.0** and remain an immutable historical reference.
2. Do not silently rewrite, delete, renumber or repurpose an approved scenario ID.
3. Corrections to wording that do not change expected behaviour may be made with a dated change-log entry explaining the correction.
4. A change to expected behaviour, scope, outcome or verification burden requires an explicit owner decision and a recorded change entry. Preserve the previous wording and rationale in the change history.
5. New scenarios receive the next available stable ID, beginning at **AC-062**. IDs are never reused, including for withdrawn or superseded scenarios.
6. The current approved baseline is cumulative: it contains the original 62 plus later additions explicitly approved for the relevant stage/release. Proposed items do not count as approved acceptance scope.

Baseline version numbers describe approved scope snapshots, not software versions. Increment the baseline version whenever an owner-approved change alters normative acceptance scope. Record the approval date and the IDs added, changed, deferred or retired.

## 3. Classify every discovery

Every candidate is classified before it is added to the normative acceptance matrix.

| Classification | Meaning | Handling |
| --- | --- | --- |
| Clarification | Existing requirement is ambiguous or lacks a precise observable outcome. | Link to the existing AC; clarify wording and record whether behaviour changed. Owner approval is required if the expected outcome changes. |
| Missing acceptance coverage | A distinct user-visible path, boundary, failure or recovery case is not adequately covered by existing scenarios. | Propose a new AC ID, or split an existing scenario only where traceability is preserved. |
| Defect / regression | Implemented behaviour violates an existing approved requirement or a previously verified behaviour. | Link the defect to the existing AC. Add a new AC only if the failure reveals a distinct reusable acceptance obligation, not merely to inflate coverage. |
| Product enhancement | New or improved value beyond the current approved requirement. | Add to the enhancement backlog and assess for a future stage or explicit scope change. It is not automatically Phase 1 acceptance scope. |

A discovery may expose more than one issue. Keep the records linked, but do not collapse a defect, missing acceptance case and enhancement into one ambiguous ticket.

## 4. Discovery sources and review triggers

Revisit acceptance coverage when any of the following occurs:

- A user journey, prototype or usability session reveals confusion, an unintended action or an unmet need.
- Implementation exposes a domain, persistence, concurrency, accessibility, privacy or platform edge case.
- A test finds a meaningful path not represented by the existing matrix.
- A real-device run differs from simulator or automated behaviour.
- A product decision, PRD requirement, design or supported-platform assumption changes.
- A defect, support report or user-research finding indicates a recurring risk.
- A stage exit review identifies an uncovered user outcome.

Do not add scenarios merely because a technical implementation has many branches. Add them when they protect a distinct user outcome, important invariant, risk, or platform obligation.

## 5. Candidate record and approval

Each proposed addition or material change must record:

- Candidate ID (or existing AC ID for a clarification/defect).
- Classification and concise scenario title.
- User intent, context and the problem or risk being protected.
- Observable action/path and expected result, including relevant failure/recovery outcome.
- Why existing scenarios do not already cover it; link related ACs to avoid duplication.
- Source: user research, observed test, implementation discovery, decision, defect or platform evidence.
- Proposed stage and rationale for inclusion or deferral.
- Dependencies, unresolved decisions and explicit exclusions.
- Verification method: automated, manual, accessibility, security/privacy or platform/device.
- Priority/severity and the owner decision: Proposed, Approved, Deferred, Rejected or Superseded.
- Decision owner and date, plus links to issue/PR/test/evidence when available.

The product owner explicitly approves changes to normative acceptance scope. An agent, engineer, test author, reviewer or green CI run cannot approve scope by implication. A proposal may be investigated or tested before approval, but it must remain visibly proposed and must not be counted as an approved requirement or a passed acceptance scenario.

## 6. Versioning and traceability

Maintain three distinct views:

1. **Original baseline:** the immutable 62-scenario v1.0 reference.
2. **Change log / discovery register:** all proposals and approved changes, including rejected, deferred and superseded decisions.
3. **Current approved matrix:** the cumulative set of scenarios approved for the current stage/release, with stable IDs and explicit baseline version.

For every approved change, update the acceptance matrix, evidence tracker, relevant PRD/decision/backlog references and affected issue/PR descriptions as appropriate. Preserve links between split, combined, clarified or superseded scenarios. Never silently drop an ID from historical reporting.

Report progress against both the original 62 and the current approved scope. This prevents new discoveries from hiding progress against the original commitment, while ensuring the current product is judged against all subsequently approved requirements.

## 7. Verification remains evidence-based

Adding a scenario does not make it implemented, tested or accepted. Apply the same evidence rules as the existing tracker:

- **Mapped / assessed:** implementation and verification approach are identified; code presence alone is not a pass.
- **Automated verified:** the relevant test passes on the exact reviewed commit and is linked.
- **Acceptance verified:** the complete scenario is exercised in the required environment/device and reproducible evidence is recorded.
- **Signed off:** explicit product-owner approval is recorded.

For each scenario, state any limits in what the evidence proves. A unit test does not prove a full user journey; a fresh persistence context does not prove force-quit/relaunch on a physical device; a simulator does not prove a platform capability on real hardware.

When an existing test is found to cover a newly described scenario, map the test and inspect its actual assertions before claiming coverage. Do not infer coverage from test names alone.

## 8. Scope control and stage placement

A new discovery is not automatically a Phase 1 blocker.

- Include it in the current stage only when it is necessary to satisfy the existing product promise, protect data/privacy/safety, close a material acceptance gap, or resolve a requirement already approved for that stage.
- Place valuable but non-essential new capabilities in the enhancement backlog and assign a later-stage decision.
- If an addition materially changes Phase 1 scope, estimate its impact on delivery, testing, platform support and release evidence before approval.
- Do not defer a genuine defect or data-integrity/privacy risk by mislabelling it an enhancement.
- Do not expand scope solely to make the product more sophisticated. Prefer the smallest scenario set that adequately protects the user's intended outcome.

## 9. Review cadence

Review discovery candidates during:
- acceptance-mapping and test-design work;
- implementation PRs when new behaviours or edge cases are exposed;
- usability/accessibility and real-device testing;
- defect triage;
- each stage exit review.

A lightweight review is sufficient when there are no candidates. Record “no baseline changes” rather than inventing additions to demonstrate activity.

## 10. Change log

| Date | Baseline | Change | Decision |
| --- | --- | --- | --- |
| 2026-11-30 | v1.0 | Original 62 scenarios approved, including AC-021a and AC-021b as separate rows. | Approved baseline; implementation and release not thereby approved. |
| 2026-12-02 | v1.0 governance adopted | Introduce controlled discovery, stable additive IDs from AC-062, classification, explicit scope approval and dual progress reporting. | Merged through PR [#23](https://github.com/melusi-k/account/pull/23) after review and CI. No scenarios added; original 62 remain unchanged. |

## 11. Current state

- Original baseline v1.0: 62 approved scenarios.
- Additional scenarios approved under this policy: none recorded yet.
- Next available scenario ID: AC-062.
- No Phase 1 acceptance, release or implementation status is implied by this policy.

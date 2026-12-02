# Claims and Evidence

**Purpose:** Make engineering and product-delivery statements independently verifiable.

**Applies to:** Human contributors, coding agents, review agents and automated workflows.

**Authority:** This document supplements `AGENTS.md`, the product requirements, the acceptance matrix and the repository's Definition of Done. It does not override them.

## 1. Core rule

A claim is a specific statement about repository state, behaviour, quality, security, accessibility, delivery or completion that could be shown to be true or false.

**Do not report an outcome as complete merely because code was written, a tool returned successfully, or an agent says it is complete.** State what changed, identify evidence, describe what would falsify the claim, and disclose what remains unverified.

Claims are not a substitute for requirements, tests, code review, owner decisions or release gates. A passing test proves only the behaviour it actually exercises.

## 2. When a claim is required

Create or update claims for material delivery statements, including:

- A requirement or acceptance criterion is implemented.
- A bug is fixed or a regression is prevented.
- A domain rule, persistence guarantee or migration works.
- A security, privacy, accessibility, performance or reliability property is satisfied.
- A build, test suite, workflow or release gate passed.
- A design or product decision has been implemented as approved.
- A backlog item, milestone or release is complete.

Routine edits that make no material behavioural or delivery assertion do not need a standalone claim. Group tightly related claims when they share the same implementation and evidence, but keep each statement independently falsifiable.

## 3. Required claim record

Use this structure in a PR description, issue, or a linked claim record. Keep the record close to the work; do not create a large permanent ledger of every trivial code change.

```markdown
### CLAIM-ID — concise title

- **Statement:** One observable, bounded assertion.
- **Scope:** Requirement / acceptance-criteria IDs and affected user-visible or system behaviour.
- **Implementation:** PR, commit SHA, and relevant file or symbol references.
- **Evidence:** Exact test names, commands, workflow run/check links, outputs, or manual test record.
- **Falsification:** A concrete counterexample, failure condition, or test that would disprove the statement.
- **Independent verification:** Reviewer/agent, method, result, and date; or "Not yet independently verified".
- **Limitations:** Untested paths, environment constraints, known gaps and assumptions.
- **Status:** Proposed | Implemented-unverified | Verified | Failed | Blocked | Superseded
```

Use stable, unique IDs within the relevant issue or PR (for example, `ACC-ISSUE-123-01`). Do not reuse an ID for a different assertion.

## 4. Evidence standards

Evidence must be specific, attributable and reproducible where practical.

### Automated evidence

Record:

- The exact command or workflow/check name.
- The exact commit SHA tested (full SHA preferred).
- The environment where it ran when environment affects the result (Xcode, SDK, simulator/runtime, OS, tool version).
- The result, including relevant failure output or a link to the run.
- The test names or scenarios that exercise the claim.

A green check on an earlier commit does not verify a later PR head. If the head changes, rerun affected checks and refresh the evidence. Do not hide failures, weaken tests, or retry only to manufacture a green result.

For pull requests, confirm that the expected workflow actually ran for the current PR head. A workflow run on `main`, a different branch, or an earlier SHA is not PR-head evidence. An empty check list or missing run is **not a pass**; report it as missing evidence and resolve the trigger/configuration gap before treating the gate as satisfied.

### Manual and device evidence

Record the device/simulator model, OS version, setup, steps, expected result, actual result, date and tester. Attach screenshots, recordings or logs only when they add useful evidence and contain no secrets or unnecessary personal data.

A simulator result does not prove real-device behaviour. A visual inspection does not prove persistence, concurrency safety or domain correctness.

### Design, product and decision evidence

Link the approved requirement, acceptance criterion, design revision or recorded owner decision. Distinguish design acceptance from implementation verification, and implementation verification from release acceptance.

### Evidence quality

- Link primary evidence (source, test, workflow run, device record), not only an agent's summary.
- Quote only the output needed to support the claim; retain enough context to reproduce it.
- Separate observed facts from assumptions, inference and proposals.
- If evidence is unavailable, stale, partial or inconclusive, say so and leave the claim unverified or blocked.
- Never fabricate test output, review activity, device coverage, approval or a workflow result.

## 5. Verification and independence

The authoring agent is responsible for supplying accurate implementation details and evidence. **The authoring agent cannot independently verify its own claim.**

Independent verification must be performed by a different reviewer or agent, or by an automated control whose result is independently inspectable. The verifier should:

1. Read the claim and its stated scope.
2. Inspect the referenced implementation at the recorded SHA.
3. Inspect or execute the cited evidence where access permits.
4. Attempt the stated falsification case, or assess whether the evidence meaningfully covers it.
5. Record the result and any limitations.

A reviewer who only reads the PR description has not independently verified the implementation. Automated checks can provide independent evidence for the checks they execute, but do not replace review of untested behaviour.

Record the verifier's identity/role and method. If independent verification has not happened, state that explicitly; do not imply approval through silence, assignment, a comment, or a bot event.

## 6. Status definitions and transitions

| Status | Meaning |
| --- | --- |
| Proposed | The assertion and its verification approach are defined; implementation is not yet evidenced. |
| Implemented-unverified | The change exists, but sufficient evidence or independent verification is outstanding. |
| Verified | Evidence supports the bounded assertion, and independent verification is recorded. |
| Failed | Evidence contradicts the assertion or a falsification case has been reproduced. |
| Blocked | Verification cannot proceed because a named dependency, permission, environment or decision is missing. |
| Superseded | A newer claim or implementation replaces this one; link the replacement. |

Permitted progression is evidence-driven, not time-driven. A claim may move from Failed or Blocked back to Implemented-unverified only after the implementation or blocking condition changes and new evidence is supplied. A Verified claim must be reopened if its supporting implementation changes, its evidence is invalidated, or a relevant regression is found.

Do not use "Verified" to mean merely merged, approved, built, or tested. State those outcomes separately.

## 7. Agent operating contract

### Acceptance-scope changes

When implementation, testing or user evidence reveals a potential acceptance gap, agents must follow [docs/ACCEPTANCE-DISCOVERY.md](docs/ACCEPTANCE-DISCOVERY.md). Preserve the original approved baseline; classify the finding as clarification, missing acceptance coverage, defect/regression or product enhancement; link existing criteria before proposing a new one; and keep unapproved candidates visibly proposed. Agents must not add, remove, renumber or materially change normative acceptance scope without an explicit product-owner decision. A green check, implementation convenience or agent recommendation is not scope approval. When scope is approved, update the current matrix, evidence tracker and relevant PRD/backlog references while retaining the original-baseline reporting view.


Every agent working in this repository must:

- Read `AGENTS.md`, this file, and the relevant product/technical source of truth before making material changes.
- Identify the claims its work intends to satisfy and link them to requirements or acceptance criteria.
- Keep changes focused and avoid claiming scope not implemented.
- Report exact commit SHAs and exact-head evidence.
- Distinguish implemented, tested, independently verified, owner-approved and merged states.
- Preserve failed and inconclusive results in its handover.
- Declare assumptions and unresolved decisions rather than silently choosing product behaviour.
- Never claim another agent or human reviewed work unless a recorded review supports that statement.
- Never self-approve, self-merge, or treat tool access as product-owner authorisation.
- Respect repository rules for secrets, privacy, data handling, branch protection and merge authority.

If an agent cannot inspect a required source or run a required check, it must say so and identify the missing evidence. It must not fill the gap with a plausible-sounding summary.

## 8. Relationship to delivery gates

Claims support, but do not replace, the repository's Definition of Ready, Definition of Done, acceptance matrix, CI checks, code review, security/privacy review, real-device acceptance or explicit owner decisions.

A PR may be technically correct while still lacking product approval or release evidence. Conversely, a merged PR is not proof that every claim in it is verified or that a milestone is complete.

Never change branch protection, rulesets, CODEOWNERS or merge policy as part of claims administration without explicit owner authorisation. Merge only with explicit owner authorisation and after the repository's applicable checks and review requirements are satisfied.

## 9. Privacy and safe evidence

Do not place credentials, tokens, private keys, provisioning profiles, production data, personal financial details or other sensitive user data in claims, PRs, logs or screenshots. Redact evidence safely while preserving enough non-sensitive context to understand the result. Prefer synthetic test fixtures.

## 10. Suggested claim quality checklist

Before marking a claim Verified, confirm:

- [ ] The statement is bounded, observable and linked to requirements/ACs.
- [ ] The implementation reference identifies the exact commit SHA.
- [ ] Evidence is primary, relevant, reproducible and from that exact SHA.
- [ ] The evidence actually covers the assertion; its limits are disclosed.
- [ ] A meaningful falsification condition has been considered.
- [ ] Independent verification is recorded and was not performed by the authoring agent.
- [ ] No unresolved failure, assumption or decision is hidden.
- [ ] Any required owner approval or separate delivery gate is recorded independently.

---

**Default reporting rule:** When in doubt, report the narrowest fact supported by the evidence and label everything else unverified.

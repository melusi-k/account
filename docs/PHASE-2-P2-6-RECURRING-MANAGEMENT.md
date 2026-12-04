# P2-6 Recurring management

Phase 2 theme 4. See [PHASE-2-PLAN.md](./PHASE-2-PLAN.md).

- A recurring commitment's detail screen lists its next six occurrences ("Next occurrences"). Each can be skipped (with a confirmation) and a skipped one can be restored.
- A skipped occurrence is only removed from the schedule (owner decision 2026-12-04). It is stored as a one-day pause interval that starts on the occurrence date. No new account state is created and no schema change or migration is needed: `CommitmentPauseIntervalRecord` and its half-open interval rule already exist, so engines, forecast, backup and restore already honour it.
- An unfinished account re-evaluates eligibility in the same transaction (AC-016): a period whose only occurrence was skipped no longer lists the commitment, and restoring adds an unanswered entry back. Completed accounts are never touched (AC-025).
- Skipping needs a date that is today or later and is a real occurrence of a recurring commitment. Repeating a skip does nothing.
- Ending a commitment from a date already exists (AC-015) and is unchanged. Occurrences after an end date never appear.
- Amounts are never shown here and nothing is predicted.

Tests: `Tests/AccountTests/RecurringManagementTests.swift`.

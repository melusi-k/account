# Phase 1 wireframes

Low-fidelity iPhone wireframes for Phase 1, derived from [PRD-001](../PRDS/PRD-001-commitments-and-monthly-account.md). Grey means structure only; no visual design is implied. Amounts, currencies and names are sample data.

There are 33 screens in five baseline images, plus one revision image with seven amendment-state screens:

| Image | Screens |
| --- | --- |
| [phase-1-wireframes-1-onboarding-and-list.png](./phase-1-wireframes-1-onboarding-and-list.png) | 1.1-1.6 Onboarding, empty and populated Commitments list |
| [phase-1-wireframes-2-add-and-validate.png](./phase-1-wireframes-2-add-and-validate.png) | 2.1-2.6 Search and filter, list options, add once-off, add recurring, validation, possible duplicate |
| [phase-1-wireframes-3-detail-and-categories.png](./phase-1-wireframes-3-detail-and-categories.png) | 3.1-3.6 Commitment detail, edit, end, delete, categories, delete-category reassignment |
| [phase-1-wireframes-4-monthly-account.png](./phase-1-wireframes-4-monthly-account.png) | 4.1-4.6 Account tab, answering, once-off partly-kept carry-forward, unanswered, completion summary |
| [phase-1-wireframes-5-6-past-accounts-settings-widgets.png](./phase-1-wireframes-5-6-past-accounts-settings-widgets.png) | 5.1-5.6 Past account, amend, amendment history, Settings, Live Activities, backup and export; 6.1-6.3 widget, Live Activity and Dynamic Island, Apple Watch |
| [phase-1-wireframes-5-amendment-states.png](./phase-1-wireframes-5-amendment-states.png) | Revision of 5.x: 5.1a past accounts list, 5.2a completed account detail, 5.3a reopen confirmation, 5.4a amendment in progress, 5.5a amendment history (field level), 5.6a completion success, 5.6b completion failed or interrupted, plus a traceability panel |

## Decisions and status

- **Decision 101 (three-tab navigation):** the root navigation is a tab bar with Commitments, Account and Settings. Recorded in PRD-001 section 11 on 2026-12-01.
- **Onboarding is a proposal:** the three-step onboarding (accounting day and currency, reminder time, optional extras) shown in screens 1.2-1.4 is a proposal. It is not yet recorded as an owner decision. PRD-001 Decision 91 fixes what onboarding must require, not its step structure.
- **Not drawn yet:** app lock screen, mid-month nudge detail, restore-merge duplicate preview, encrypted-export password screen, iOS permission prompts.
- The wireframes show intended behaviour. PRD-001 and the acceptance criteria remain the source of truth if they differ.
- **History/amendment interaction contract:** [BL-05 history and amendment flow](../BL-05-HISTORY-AND-AMENDMENT-FLOW.md) clarifies completed-version authority, the separate unfinished-amendment state, field-level change events and the resume/re-complete journey.
- **Required wireframe redraw:** [BL-05 wireframe refinements](../BL-05-WIREFRAME-REFINEMENTS.md) defines the missing Past Accounts, completed-detail, reopen-confirmation, amendment-in-progress, field-history, successful-completion and recovery states. The redraw is [phase-1-wireframes-5-amendment-states.png](./phase-1-wireframes-5-amendment-states.png); it supplements the existing 5.x baseline and does not replace it. Panel suffixes (a, b) are design references, not routes. It is a design refinement, not implementation approval.

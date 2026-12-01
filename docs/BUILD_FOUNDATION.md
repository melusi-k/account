# Initial iOS foundation

**Status:** Bootstrap implementation started under owner authorisation on 30 November 2026. This is not a release-readiness or Phase 1 sign-off.

## Project structure

- `project.yml` is the XcodeGen source of truth.
- `Sources/Account` contains the SwiftUI app entry point and initial empty commitments screen.
- `Tests/AccountTests` is the Swift Testing unit-test target.
- `AGENTS.md` records architecture, data, concurrency, accessibility and delivery rules.
- `.github/workflows/build-and-test.yml` defines the initial CI checks.

## Platform target

The current platform policy is latest major iOS plus the immediately previous major. On 30 November 2026, the working deployment target is iOS 26.0, with iOS 27 as the latest major. This target must be confirmed against the Xcode/SDK actually available on the macOS CI runner before it is treated as validated.

The workflow records the runner's macOS version, Xcode version and installed SDKs. It selects an available iPhone simulator dynamically rather than assuming a simulator model name.

## Deliberate omissions

- No commitment or accounting SwiftData entities yet. BL-01 must first settle the persistence contract, stable IDs, relationship/delete semantics and migration plan.
- No recurrence or eligibility implementation yet. BL-02 owns those deterministic domain rules.
- No network services, analytics, account system, bank integration or third-party runtime dependencies.
- No signing credentials or provisioning profiles in CI.

## Initial CI checks

- `build-and-test`: generate the project, build and run unit tests on a macOS-hosted iOS Simulator.
- `thread-sanitizer`: run the unit-test scheme with Thread Sanitizer enabled.
- `review-rules`: verify patch integrity and require issue plus AC traceability in PR descriptions.

A workflow definition is not evidence of a passing check. Record each result against the exact commit SHA after GitHub Actions has run. Do not add branch protection or change required-check settings without explicit authorisation.


## Verification status

- Bootstrap files are committed on `product/phase-1-once-off-partial-decision` and included in PR #5.
- Tracking: [BL-00 #7](https://github.com/melusi-k/account/issues/7); PR references #6 and #7.
- The initial workflow run is pending inspection. Do not treat project generation, compilation, unit tests, Thread Sanitizer or the deployment target as validated until the corresponding exact-head CI evidence is recorded.
- The first successful CI run must supply the actual Xcode version, iOS SDK versions and simulator runtime. If the runner cannot validate the iOS 26 deployment target or latest-plus-previous support policy, adjust the runner/toolchain or document the limitation before proceeding.

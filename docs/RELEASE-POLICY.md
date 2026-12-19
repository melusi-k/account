# Release policy

This policy is identical in every project repository. It is written here to be read, not paraphrased.

1. Every merge to main publishes a release, once that head's own required checks pass, from the same run and the same SHA. Publishing is part of the run that verified it, not a separate later act.
2. No release without a green run on that exact head, and never an older head published in place of a newer one.
3. A head whose run was cut by capacity, or failed, owes a release. The debt is visible in the open, names the head and the run, and is paid as soon as that head is verified. It is never skipped, and never closed by an unrelated later push.
4. Version and build number are computed from the run, never typed by hand. A deliberate version is possible but is the exception, not the path.
5. Releases publish as pre-releases by default, so the newest build never pins itself as Latest ahead of the next one.
6. When a release covers an owed head, the record says which release and which head carried it.
7. The release name and the attached build file are the same name, so a download identifies its build without opening anything.

## How this repository meets it

| Point | Where it is met |
| --- | --- |
| 1 | `.github/workflows/build-and-test.yml`, job `publish-milestone-release`. It needs `package-sideloadly-ipa`, which needs `build-and-test` and `thread-sanitizer`, and it runs on a push to `refs/heads/main`. It publishes with `--target "$GITHUB_SHA"`, the head the run verified. Pull requests do not build or validate the Release archive or IPA; those checks still run before a release is published from main. |
| 2 | The same job's `needs` gate, and the step "Refuse to publish a head that is no longer main": it compares `github.sha` with main's current tip and publishes nothing when main has moved on. |
| 3 | `.github/workflows/release-owed.yml` records merged heads that no published release covers. `.github/workflows/requeue-starved-release.yml` separately retries a push to `main` only when the failed or cancelled jobs ran zero steps. It stops at six total attempts for the same run, including the first attempt. A run cut by capacity publishes nothing. |
| 4 | The `package-sideloadly-ipa` job resolves the version as `0.<milestone>.<run number>` and the build number as the run number. The `release_version` dispatch input exists for a deliberate version, and is the exception. |
| 5 | The publish step defaults `PRERELEASE` to `true` when there is no dispatch input, so a release triggered by a merge is always a pre-release. |
| 6 | `release-owed.yml` comments on the owed head's issue: `Paid by <tag>, published from head <sha>. This head was carried by that release.` and then closes that issue. The debt issues are the workflow's own bookkeeping, so an open one always means that head still owes a release. This is the only class of issue an agent closes here: product issues are never closed by an agent, they are his. A release that already sits on main's tip settles every debt it covers in the same pass, before the workflow returns: sitting on the tip is not a reason to leave a paid debt open. |
| 7 | The packaging job names the IPA `account-v<version>.ipa` and the instructions `account-v<version>-INSTALL-SIDELOADLY.txt`, and the publish step titles the release `account-v<version>` and attaches those files under their own names. A release `account-v0.2.932` carries `account-v0.2.932.ipa`. |

## Where this repository cannot meet the policy

Nothing in the six points is unmet. Two consequences of points 2 and 6 are worth stating plainly, because they are the places where the policy looks like it contradicts itself:

- A head that is superseded before its checks finish is never published on its own, because point 2 forbids publishing an older head after a newer merge. Its debt is recorded and paid by the release that covers it, which is point 6.
- The release that pays a superseded head's debt is therefore a newer head. Point 6 is what makes that legible on the record instead of leaving it looking skipped.

Implemented on 14 December 2026. The first merge after that date is the first automatic release, and is the proof of points 1 to 5.

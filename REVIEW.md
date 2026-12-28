# Review guide

For anyone who reviews a pull request here: people and AI agents. Use the version of this file on `main`, so that a PR cannot change the rules it is judged by. Why the rules are so: [decision 0073](docs/decisions/0073-an-ai-review-of-every-pull-request.md).

## Who reviews what

AI reviews the code. The owner decides direction and risk, merges, and is responsible for what is merged. The agent that wrote a change never approves it: a review by its writer shares the writer's blind spots.

| Change | AI reviewer | Owner |
|---|---|---|
| High risk: touches a path below, or changes the store, concurrency, external writes, retention or deletion | approves | reads the PR description **and the diff of those parts** |
| Everything else | approves | reads the PR description |

High-risk paths, because a mistake there can lose the library, let feed content do harm, or change what the rules allow:

- The library: `Sources/ReaderCore/ReaderStore*.swift`, `Models.swift`, `ReaderSchema.swift`, `ContentRetention.swift`, `LegacyHandoffFolder.swift`, `Sources/UnagiReader/AppDataDirectory.swift`.
- Network and feed content: `Sources/ReaderCore/HTTPClient.swift`, `FeedClient.swift`, `FeedParser.swift`, `OPMLParser.swift`, `ArticleContent.swift`, `ArticleMarkup.swift`, `OriginalPageState.swift`, and `Sources/UnagiReader/Original*.swift` (the original page's view and bridges).
- What the app writes out: `Sources/ReaderCore/OPMLWriter.swift`, `OPMLExportFlow.swift`.
- Dependencies: `Package.swift`, `Package.resolved` ([AGENTS.md, Boundaries](AGENTS.md#boundaries): a changed dependency needs the owner's instruction).
- Build, release and rules: `.github/`, `.claude/`, `scripts/build-app.sh`, `scripts/make-dmg.sh`, `scripts/release-version.sh`, `scripts/ci-gate.sh`, `scripts/check_docs.py`, `AGENTS.md`, `REVIEW.md`.

The changed files decide the risk, not the author. If in doubt, it is high. A path counts if it is in this list on `main` or in the PR, so removing a path from the list is itself high risk.

The owner merges, or a writer on the owner's word for that PR ([Writers at the same time](AGENTS.md#writers-at-the-same-time); never a Dependabot PR), when all of these are true:

- CI is green, including `check` on a branch that is up to date with `main`.
- A reviewer that did not write the change approved the **latest** commit, in a PR comment that starts with `Approve: Yes` and gives the full SHA. A new commit needs a new approval.
- The approval is real. Agents post with the owner's GitHub account, so the comment alone does not show who wrote it: the owner checks that the review chat says the same.
- For high risk: the owner has read the diff of those parts.

## The worst failures

Look for these first. One of them is enough to block a merge.

1. **The library is lost or cannot be opened after an update.** From 1.0 nothing is lost, and an unreadable store is never deleted automatically ([specification 7.1](docs/specification.md#71-what-every-release-keeps), [decision 0003](docs/decisions/0003-beta-data-compatibility.md)). A model or schema change that `ReleaseStoreTests` does not cover is a finding.
2. **A save or change the person asked for is reported as done when it failed** ([Definition of done 5](AGENTS.md#definition-of-done)). Example: in PR #10, when a reload also failed right after a failed save, one path changed a model of the old context and returned success.
3. **The person's data enters this repository or leaves their Mac.** Real subscriptions, articles or notes in tests, logs, commits or a PR. This repository is public, and a leak cannot be taken back. In the app, the person's text never goes to an outside service ([specification 5](docs/specification.md#5-ai)), and a subscription list is written only where the person chooses (OPML export, [specification 3.5](docs/specification.md#35-adding-and-managing-subscriptions)).
4. **Feed content does more than show.** A feed, an article's HTML or an original page runs script in the article text, reads or writes a local file, or makes the app send something the person did not ask for.

## What else to look at

- **Claim and evidence.** Each "verified" or "PASS" has a command, an environment (OS, Xcode / Swift) and a commit; evidence from another commit or environment does not count. A skipped job or opt-in test is not a pass. A test run counts only if it finished (`scripts/check-test-log.sh`): exit code 0 with no summary line is not a pass. Where the specification has an acceptance scenario (`PRD-nn`), a test names it and really checks it.
- **Failure paths.** A new or changed mutating path keeps the rules of [architecture 3.1](docs/architecture.md#31-save-failure-and-recovery) and has a save-failure and a reload-failure test. After a failure, the screen and the database agree, also after a retry and a restart. Normal no-ops are not failures ([Definition of done 5](AGENTS.md#definition-of-done)); check that the code tells them apart.
- **Environment.** The checks fit the change ([architecture 5](docs/architecture.md#5-build-and-ci)), and unverified behavior stays listed as unverified. The change does not trip a [known gotcha](AGENTS.md#known-gotchas): a longer `ReaderView` modifier chain, `NSButton.performClick` in a hosted test, a hosted test that folds columns outside `SplitViewFoldTests`.
- **Scope and documents.** The PR meets the [Definition of done](AGENTS.md#definition-of-done) (one theme, a failing test first, the specification or architecture changed with the behavior, a document PR removes what it replaces). A change that can make the reader wait is checked against [specification 2.1](docs/specification.md#21-no-waiting-budgets), or listed as not measured.
- **Outside writes.** A new dependency, a push, publishing and signing stay within the owner's instruction ([Boundaries](AGENTS.md#boundaries)).
- **Places that broke before.** The store after a failed save (#10), the packaged app's signature (#12), the CI compiler (#14, #96, #266), a column fold with `.ignoresSafeArea` (#222). A change near one of them gets the check that caught it.
- Skip what CI already checks and generated files. Do not ask for features the specification does not ask for.

## How to report

- Each finding: severity (**P1** blocks merge, **P2** should fix, **nit**), file and line, and **evidence**: a failing input, a command, or the exact text in the specification it breaks. No evidence, no finding.
- **Report the kind of problem, not one line.** If the same mistake can be reached another way, say so and list the places you found.
- **At most 3 nits** per review. Leave the rest out.
- "No findings" says what was checked, over which commit, and what was not (tests not run, environments not seen).

## Rounds

- Reviews happen in the review chat. The reviewer posts only the result to GitHub: `Approve: Yes` or `Approve: No`, the full SHA, and what was checked.
- The writer keeps the record in the PR description: one line per finding, with the fix or the reason it stays. No copy of the discussion. Both are public: no personal data, no local paths. A security hole goes to the owner, not to the PR ([SECURITY.md](SECURITY.md)).
- The writer fixes every case of a finding, not only the one reported, and says how they searched for the others.
- A re-review checks the fixes and anything new in the diff, not the whole change again.
- The first review is round 1, and each re-review is one more. If P1 findings are open after round **3**, stop. The owner decides how to go on: another approach, a smaller change, or an accepted risk. A further review needs the owner's word, and the result still needs an approval on the latest commit.

## Learning from merged PRs

Every few weeks, or before a release, read the PRs merged since the last look. A bug that came back in two or more of them becomes a test, a check in a script, or a line in this file.

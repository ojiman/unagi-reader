# 0073 An AI review of every pull request, by risk, with a round limit

- Status: valid (approved when its PR is merged)
- Date: 2026-12-26
- Decider: the owner, in the chat: the review rules of the owner's other project fit here too, adjusted to this app.
- Replaces: point 5 of 0062 (an independent review only for the store, concurrency, external writes, retention or deletion)

## Why

The review checklist said what to look at, not who approves, when the owner can merge, or when a review stops. Codex's `Approve: Yes` comment was a habit. A pull request that changed the review rules was judged by its own version of them. #471 took five rounds, and three of them found the same kind of mistake one place at a time. Anthropic's "Rethinking Claude Code best practices" (2026-12-16) recommends the same shape: a `REVIEW.md` read from the default branch, a reviewer that is not the writer, risk decided by paths, and a cap on nits.

## Decision

1. `REVIEW.md` holds the review rules; `docs/review-checklist.md` is removed. The version on `main` applies.
2. Every pull request gets an AI review by an agent that did not write it. The owner reads the description, and also the diff of high-risk changes as `REVIEW.md` defines them. Only `REVIEW.md` says which changes need the owner's reading of the diff.
3. The owner merges (or a writer on the owner's word, as before) when CI is green and the latest commit has an `Approve: Yes` with its full SHA, which the owner checks against the review chat.
4. Findings need evidence and name the kind of problem; at most three nits. The writer fixes every case and records each finding in the PR description.
5. After round 3 with P1 findings open, the review stops and the owner decides how to go on.

## Not included

No change to the product, the ruleset or who merges (still the owner, or a writer on the owner's word). Deny rules, hooks and a tag ruleset are a separate issue.

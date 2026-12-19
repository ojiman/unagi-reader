---
name: release
description: Prepare an Unagi Reader release (1.0.1, 1.1.0, ...) up to the draft that the owner checks and publishes. Use when the owner asks to make, prepare or ship a version, or asks what the next release holds.
---

# Prepare a release

The rules are in [decision 0072](../../../docs/decisions/0072-agents-prepare-a-release.md) and [decision 0071](../../../docs/decisions/0071-semantic-versions-and-a-milestone-per-release.md). This file is only the steps. Talk to the owner in Japanese; write the milestone, the notes and anything on GitHub in English.

**Never:** publish a release (`gh release edit --draft=false`, or the web page), move or delete a pushed tag, push to `main`, or open the person's real library.

## 1. See what is waiting

```sh
git fetch --tags origin
last=$(git describe --tags --abbrev=0 origin/main)
git log --oneline "$last"..origin/main
gh pr list --state merged --base main --search "merged:>=$(git log -1 --format=%cs "$last")" --json number,title,closingIssuesReferences
```

Keep the PRs merged after `$last`. Dependabot's ("Bump …"), `docs:`, `test:` and `ci:` PRs change nothing in the app, so they go in no milestone and no notes.

## 2. Propose the version

- Only `fix:` (and the kinds above): PATCH, `1.0.1`.
- Any `feat:`, or a changed behavior a person relies on: MINOR, `1.1.0`.
- A higher macOS floor or a removed feature: MAJOR. Tell the owner first; it needs a decision.

## 3. The milestone

```sh
gh api repos/ojiman/unagi-reader/milestones -f title=<version>      # only when it does not exist
gh issue edit <n> <n> --milestone <version>
gh issue list --milestone <version> --state all
```

Add the issues the kept PRs closed. Do not move an issue the owner put in another milestone. Then tell the owner: the version, each issue in one line, and any open issue left in the milestone.

## 4. Wait for the owner's word

Tag only after the owner names the version in the chat ("1.0.1 を出して"). Then check all of these, and stop and report if one fails:

```sh
gh issue list --milestone <version> --state open      # empty
gh run list --workflow ci.yml --branch main --limit 1 --json headSha,conclusion   # success, headSha = origin/main
python3 scripts/check_docs.py --online                 # OK
```

## 5. The tag

An annotated tag on `origin/main`, like `v1.0.0`:

```sh
git tag -a v<version> origin/main -m "Unagi Reader <version>"
git push origin v<version>
```

`release.yml` builds the DMG, its SHA-256 and the attestation, and creates a draft release. Wait for it (`gh run watch`), then check that the draft has `UnagiReader-<version>.dmg` and its `.sha256`. If the run fails, report it; do not delete the tag.

## 6. The notes

Read the draft's notes (`gh release view v<version> --json body`). Replace the first line, "**Before publishing:** …", with:

```markdown
## What changed

- <one line per issue, as a person sees it, with the issue link>
```

Keep the Install and Check the download sections as `release.yml` wrote them. Write with `gh release edit v<version> --notes-file <file>`, which keeps the draft a draft.

## 7. Hand over to the owner

Tell the owner, in Japanese:

- the draft's link;
- to install the DMG on macOS 27 over the current version, open it, and check that subscriptions, read state, Stars and the note are kept;
- each change to look at in the real app, and what CI and the PRs left unverified;
- that publishing is theirs, and a published DMG is never replaced.

## 8. After the owner publishes

When the owner says it is published, close the milestone:

```sh
gh api -X PATCH repos/ojiman/unagi-reader/milestones/<number> -f state=closed
```

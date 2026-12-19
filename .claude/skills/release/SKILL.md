---
name: release
description: Prepare an Unagi Reader release (1.0.1, 1.1.0, ...) up to the draft that the owner checks and publishes, or report what the next release would hold. Use when the owner asks to make, prepare or ship a version, or asks what the next release holds.
---

# Prepare a release

The rules are in [decision 0072](../../../docs/decisions/0072-agents-prepare-a-release.md), [0071](../../../docs/decisions/0071-semantic-versions-and-a-milestone-per-release.md) and [0068](../../../docs/decisions/0068-an-ad-hoc-signed-dmg-on-github-releases.md). This file is only the steps. Talk to the owner in Japanese; write the milestone, the notes and anything on GitHub in English.

**Never:** publish a release (`gh release edit --draft=false`, or the web page), move or delete a pushed tag, push to `main`, or open the person's real library.

**What the owner asked decides how far to go.** A question ("what is in the next release?") gets steps 1 and 2 and stops: no milestone, no issue edits. A request to prepare or make a release goes through step 3. Steps 4 to 6 need the owner to name the version in the chat ("1.0.1 を出して").

**Run each block as one command, and stop at the first failure.** Every block ends with `exit 1` when a command fails or a check does not hold. Then tell the owner what failed; do not work around it. A new shell keeps no variables: set `repo`, `version`, `tag`, `candidate` and `ms` again at the top of each block.

## 1. See what is waiting

The base is the latest **published** release. A draft, or a tag whose build failed, is not a base.

```sh
repo=ojiman/unagi-reader
git fetch --tags origin || exit 1
base=$(gh release list --repo "$repo" --exclude-drafts --exclude-pre-releases --json tagName,isLatest \
    --jq '.[] | select(.isLatest) | .tagName') && [ -n "$base" ] || { echo "no published release found"; exit 1; }
candidate=$(git rev-parse origin/main) || exit 1
echo "base $base, candidate $candidate"
shas=$(git rev-list --reverse "$base..$candidate") || { echo "cannot list the commits"; exit 1; }
[ -n "$shas" ] || { echo "nothing since $base"; exit 0; }
for sha in $(printf '%s\n' "$shas"); do
    line=$(gh pr list --repo "$repo" --state merged --base main --search "$sha" \
        --json number,title,mergeCommit,closingIssuesReferences \
        --jq ".[] | select(.mergeCommit.oid == \"$sha\") | \"\(.number)\t\(.title)\tfixes \([.closingIssuesReferences[].number])\"") ||
        { echo "cannot search for $sha"; exit 1; }
    echo "${line:-$sha: no PR}"
done
```

Every commit on `main` comes from one PR, so each line is one PR in the release; the search can also find a PR that only mentions the commit, so the block keeps the PR whose merge commit it is. A commit with no PR is a surprise: tell the owner. Dependabot's ("Bump …"), `docs:`, `test:` and `ci:` PRs change nothing in the app; they go in no milestone and no notes.

## 2. Propose the version

- Only `fix:` (and the kinds above): PATCH, `1.0.1`.
- Any `feat:`, or a changed behavior a person relies on: MINOR, `1.1.0`.
- A higher macOS floor or a removed feature: MAJOR. Tell the owner first; it needs a decision.

Tell the owner the version, the candidate commit and each app change in one line. For a question, stop here.

## 3. The milestone

```sh
repo=ojiman/unagi-reader; version=1.0.1   # the proposed version
ms=$(gh api "repos/$repo/milestones?state=all&per_page=100" --jq ".[] | select(.title == \"$version\") | .number") ||
    { echo "cannot read the milestones"; exit 1; }
echo "milestone $version: ${ms:-none}"
```

- **No milestone yet:** create it, and add each issue the app PRs closed that is in no milestone. An issue already in another milestone was put there by the owner: leave it and report it.
  ```sh
  repo=ojiman/unagi-reader; version=1.0.1
  ms=$(gh api "repos/$repo/milestones" -f title="$version" --jq .number) && [ -n "$ms" ] ||
      { echo "cannot create milestone $version"; exit 1; }
  for n in <n> <n>; do
      current=$(gh issue view "$n" --repo "$repo" --json milestone --jq '.milestone.title // ""') ||
          { echo "cannot read #$n"; exit 1; }
      if [ -z "$current" ]; then
          gh issue edit "$n" --repo "$repo" --milestone "$version" >/dev/null || { echo "cannot add #$n"; exit 1; }
      else
          echo "#$n is in milestone $current: left for the owner"
      fi
  done
  echo "milestone $version is number $ms"
  ```
- **It exists:** the owner may have changed it. Add nothing and remove nothing. Report the issues from step 1 that are not in it, and let the owner decide.

Then show the owner the milestone as it is: `gh issue list --repo "$repo" --milestone "$version" --state all`.

## 4. Check before the tag

Only after the owner names the version. Read everything again, because `main` may have moved:

```sh
git fetch --tags origin && git rev-parse origin/main
```

If the commit differs from the candidate in step 2, run steps 1 and 2 again. If an app PR was added, tell the owner and wait for their word again. Then all of these must pass:

```sh
repo=ojiman/unagi-reader; version=1.0.1; tag=v$version; candidate=<the commit>; ms=<the milestone number>
# 1. The milestone exists, is open and has no open issue. (`gh issue list --milestone` returns nothing
#    for a milestone that does not exist, so it proves nothing.)
[ -n "$ms" ] || { echo "no milestone number"; exit 1; }
m=$(gh api "repos/$repo/milestones/$ms" --jq '"\(.title) \(.state) \(.open_issues)"') || { echo "cannot read milestone $ms"; exit 1; }
[ "$m" = "$version open 0" ] || { echo "milestone: $m"; exit 1; }
# 2. The latest ci.yml run on main is for the candidate, is completed, and passed. An earlier success for
#    the same commit does not count when a later run failed.
latest=$(gh run list --repo "$repo" --workflow ci.yml --branch main --limit 1 --json headSha,status,conclusion \
    --jq '"\(.[0].headSha) \(.[0].status) \(.[0].conclusion)"') || { echo "cannot read the CI runs"; exit 1; }
[ "$latest" = "$candidate completed success" ] || { echo "latest ci.yml run on main: $latest"; exit 1; }
# 3. The documents check passes at the candidate, in a temporary worktree.
check=$(mktemp -d /private/tmp/unagi-reader-release-check.XXXXXX) || exit 1
git worktree add --detach "$check/tree" "$candidate" || { echo "cannot make the worktree"; exit 1; }
(cd "$check/tree" && python3 scripts/check_docs.py --online)
rc=$?                                           # not `status`: it is read-only in zsh
git worktree remove "$check/tree" || { echo "cannot remove $check/tree (documents check exit $rc)"; exit 1; }
[ "$rc" -eq 0 ] || { echo "documents check failed"; exit 1; }
# 4. The tag exists nowhere. If it exists, do not reuse, move or delete it.
if git rev-parse -q --verify "refs/tags/$tag" >/dev/null; then echo "$tag exists locally"; exit 1; fi
git ls-remote --exit-code --tags origin "refs/tags/$tag" >/dev/null
case $? in
    2) ;;                                       # absent: the only answer that lets the tag go ahead
    0) echo "$tag exists on GitHub"; exit 1 ;;
    *) echo "cannot reach GitHub"; exit 1 ;;
esac
echo "all checks passed for $tag at $candidate"
```

A push that changed only Markdown or `docs/` starts no run on `main`, so check 2 can fail only because the latest run is for an older commit. Then start a run on `main`, and run the checks again once it passed:

```sh
repo=ojiman/unagi-reader; candidate=<the commit>
gh workflow run ci.yml --repo "$repo" --ref main || { echo "cannot start ci.yml"; exit 1; }
run=
for i in $(seq 30); do
    run=$(gh run list --repo "$repo" --workflow ci.yml --branch main --event workflow_dispatch --commit "$candidate" \
        --limit 1 --json databaseId --jq '.[0].databaseId // empty') || { echo "cannot read the CI runs"; exit 1; }
    [ -n "$run" ] && break
    sleep 10
done
[ -n "$run" ] || { echo "no ci.yml run for $candidate on main"; exit 1; }
gh run watch "$run" --repo "$repo" --exit-status || { echo "ci.yml run $run failed"; exit 1; }
```

If `main` moved before the run started, its commit is not the candidate: go back to the start of this step.

## 5. The tag

An annotated tag on the exact commit that passed step 4, like `v1.0.0`. Push only that ref, and only when the tag was made and names the candidate:

```sh
repo=ojiman/unagi-reader; version=1.0.1; tag=v$version; candidate=<the commit>
git tag -a "$tag" "$candidate" -m "Unagi Reader $version" || { echo "cannot make $tag"; exit 1; }
[ "$(git rev-parse "$tag^{commit}")" = "$candidate" ] || { echo "$tag does not name $candidate"; exit 1; }
git push origin "refs/tags/$tag" || { echo "cannot push $tag"; exit 1; }
```

## 6. The draft and its notes

`release.yml` builds the DMG, its SHA-256 and the attestation, and creates a draft release. Watch that run, for this tag and commit, and only then read the draft:

```sh
repo=ojiman/unagi-reader; version=1.0.1; tag=v$version; candidate=<the commit>
run=
for i in $(seq 30); do
    run=$(gh run list --repo "$repo" --workflow release.yml --event push --commit "$candidate" --json databaseId,headBranch \
        --jq "[.[] | select(.headBranch == \"$tag\") | .databaseId][0] // empty") || { echo "cannot read the runs"; exit 1; }
    [ -n "$run" ] && break
    sleep 10
done
[ -n "$run" ] || { echo "no release run for $tag"; exit 1; }
gh run watch "$run" --repo "$repo" --exit-status || { echo "release run $run failed"; exit 1; }
draft=$(gh release view "$tag" --repo "$repo" --json isDraft,assets --jq '"\(.isDraft) \([.assets[].name] | sort | join(" "))"') ||
    { echo "cannot read the release $tag"; exit 1; }
[ "$draft" = "true UnagiReader-$version.dmg UnagiReader-$version.dmg.sha256" ] || { echo "unexpected release: $draft"; exit 1; }
echo "draft $tag is ready"
```

If the block fails, tell the owner; do not delete the tag.

Write the notes from the milestone as it is now, so the owner's changes count:

```sh
repo=ojiman/unagi-reader; version=1.0.1; tag=v$version
issues=$(gh issue list --repo "$repo" --milestone "$version" --state all --json number,title \
    --jq '.[] | "#\(.number) \(.title)"') || { echo "cannot read milestone $version"; exit 1; }
[ -n "$issues" ] || { echo "milestone $version has no issues"; exit 1; }
body=$(gh release view "$tag" --repo "$repo" --json body --jq .body) || { echo "cannot read the draft $tag"; exit 1; }
printf '%s\n\n---\n%s\n' "$issues" "$body"
```

Replace the first line, "**Before publishing:** …", with:

```markdown
## What changed

- <one line per issue, as a person sees it, with the issue link>
```

Keep the Install and Check the download sections as `release.yml` wrote them. Write with `gh release edit "$tag" --repo "$repo" --notes-file <file>`, which keeps the draft a draft.

## 7. Hand over to the owner

Tell the owner, in Japanese:

- the draft's link;
- to install the DMG on macOS 27 over the current version, open it, and check that subscriptions, read state, Stars and the note are kept;
- each change to look at in the real app, and what CI and the PRs left unverified;
- that publishing is theirs, and a published DMG is never replaced.

## 8. After the owner publishes

When the owner says it is published, check it and close the milestone:

```sh
repo=ojiman/unagi-reader; version=1.0.1; tag=v$version; ms=<the milestone number>
draft=$(gh release view "$tag" --repo "$repo" --json isDraft --jq .isDraft) || { echo "cannot read the release $tag"; exit 1; }
[ "$draft" = false ] || { echo "$tag is not published (isDraft=$draft)"; exit 1; }
gh api -X PATCH "repos/$repo/milestones/$ms" -f state=closed >/dev/null || { echo "cannot close milestone $ms"; exit 1; }
```

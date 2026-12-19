# 0072 Agents prepare a release; the owner checks and publishes

- Status: valid (approved when its PR is merged)
- Date: 2026-12-19
- Decider: the owner, in the chat: agents should do as much of a release as they safely can, and the steps should be a skill.

## Why

Decision 0071 made the owner the only one who creates a milestone and adds issues to it. The other steps (the version, the tag, the notes) were not written down for an agent. So every release waited on the owner for work an agent can do from Git and GitHub alone.

Two steps cannot move. Publishing is the one step that cannot be undone: a published DMG is never replaced (decision 0068). And checking that an update keeps the library means installing over the person's real library, which no agent may touch (AGENTS.md, Boundaries).

## Decision

1. **The milestone.** When the owner asks to prepare a release, an agent creates the milestone, adds issues to it and proposes the version by decision 0071's rules. A question about what the next release holds gets an answer only, with no change on GitHub. The owner can add, move or remove any issue, and the owner's choice wins: an agent does not undo it, and does not move an issue out of another milestone.
2. **The tag.** An agent pushes the tag `vX.Y.Z` on `main` only when all of these hold:
   - the owner named that version in the chat;
   - the milestone exists and has no open issue;
   - the latest `ci.yml` run on `main` is for the exact commit the tag names, and it passed;
   - no tag of that name exists yet, locally or on GitHub.
   An agent never moves or deletes a tag.
3. **The notes.** An agent writes what changed into the draft release that `release.yml` creates.
4. **The owner** installs the draft DMG on macOS 27 over the current version, checks that the library is kept, and publishes. No agent publishes, and no workflow publishes.
5. The steps are in the project skill [`release`](../../.claude/skills/release/SKILL.md). Any agent follows them, Codex included.

This replaces the part of decision 0071 that made the milestone the owner's alone, and the part of decision 0068 that had the owner push the tag. The rest of both stands.

## Does not include

- A trigger that tags or releases without the owner's word (AGENTS.md: no unattended workers).
- Any change to `release.yml`, signing or notarization.

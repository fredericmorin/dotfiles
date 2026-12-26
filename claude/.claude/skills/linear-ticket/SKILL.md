---
name: linear-ticket
description: "Keep a Linear issue's status in step with the work (In Progress, In Review, Done) through a Linear MCP server. Use when the first message has a \"Linear ticket: issue <ID>, team <key>\" line (the Herdr Board's Start), or when the user asks to move or update a Linear issue."
---

# Keep the Linear issue updated

The ticket line gives the issue's identifier (`ENG-123`) and its team's key
(`ENG`). Use them as given; don't search for the issue.

## Milestones

Move the issue at each milestone, as soon as it happens:

| Milestone | Status |
|---|---|
| The plan is approved and implementation starts (or work starts without a plan) | the team's first `started` status (In Progress) |
| The PR/MR is opened | a `started` status whose name contains "review" (In Review) |
| The work is committed and pushed to main/master, the PR/MR is merged, or it's deployed when the project deploys | the team's first `completed` status (Done) |

- The Board already moved the issue to In Progress (and assigned it) when the
  session started: don't move it again for that milestone unless it's still
  in an earlier status.
- Only move to a status that exists. If the team has no review status, the
  issue stays in In Progress until Done.
- Never move an issue backwards, and never past the milestone actually
  reached: a commit not yet pushed, or a push to another branch, is not Done.
  Linear's own GitHub/GitLab integration may have moved it already (an MR on
  the issue's branch): leave a status that's already at or past the milestone.
- Moving the issue is the only update: don't comment, retitle, reassign or edit
  the description unless the user asks. The workspace is shared.

## Calls

The tools are on a Linear MCP server: `mcp__linear__*` (Linear's own server,
added to Claude Code) or `mcp__claude_ai_Linear__*` (the claude.ai connector),
whichever is loaded (load them with ToolSearch if they're deferred).

1. Read the issue once, the first time you need it: `get_issue {id: "<ID>"}`
   gives its current status.
2. Read the team's statuses once: `list_issue_statuses {team: "<key>"}`. Each
   has a `type` (`triage`, `backlog`, `unstarted`, `started`, `completed`,
   `canceled`) and an order; "first" means first in that order. Match names
   case-insensitively.
3. Move the issue: `save_issue {id: "<ID>", state: "<status id or name>"}`.

If a call fails (no Linear MCP server, not signed in, 401/403, network), tell
the user in one line what failed and keep working. Don't retry in a loop.

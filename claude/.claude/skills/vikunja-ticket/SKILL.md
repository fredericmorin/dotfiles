---
name: vikunja-ticket
description: "Keep a Vikunja ticket's kanban card in step with the work (Doing, Review, Done) through the vikunja MCP server. Use when the first message has a \"Vikunja ticket: task <id>, project <id>, kanban view <id>\" line (the Herdr Board's Start), or when the user asks to move or update a Vikunja ticket."
---

# Keep the Vikunja card updated

The ticket line gives three numbers: `task`, `project` and `view` (the
project's kanban view). Use them as given; don't search for the task.

## Milestones

Move the card at each milestone, as soon as it happens:

| Milestone | Bucket |
|---|---|
| The plan is approved and implementation starts (or work starts without a plan) | Doing |
| The PR/MR is opened | Review |
| The work is committed and pushed to main/master, the PR/MR is merged, or it's deployed when the project deploys | Done |

- Only move to a bucket that exists. If there's no Review bucket, the card
  stays in Doing until Done.
- Never move a card backwards, and never past the milestone actually reached:
  a commit not yet pushed, or a push to another branch, is not Done.
- Don't move the card for planning: the Board already put it in Plan or Doing.
- Moving the card is the only update: don't comment, retitle or edit the
  description unless the user asks.

## Calls

The tools are on the `vikunja` MCP server (load them with ToolSearch if they're
deferred). Buckets and moves go through `do_action`:

1. Read the buckets once, the first time you need one:
   `do_action {action: "buckets_list", arguments: {project, view}}`.
   Match the bucket titles case-insensitively, ignoring surrounding spaces
   ("Doing" = "doing").
2. Move the card:
   `do_action {action: "task_bucket_update", arguments: {project, view, bucket: <bucket id>, task_id: <task>}}`.
   Moving into the view's done bucket also marks the task done.

If a call fails (no MCP server, 401/403, network), tell the user in one line
what failed and keep working. Don't retry in a loop.

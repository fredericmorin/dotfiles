---
name: fanout-run-step
description: Spawn one worktree and one Claude Code session per sidecar prompt of one step of a fan-out plan written with fanout-plan. Use after the user has reviewed the plan and says go, spawn, fan out, or launch the sessions; also for "/fanout-run-step <plan>".
argument-hint: "<tmp/plan.md> [--step N] [--only 1,3] [-B base-ref] [--fork] [--background] [--model m] [--effort level]"
---

# Fan out one step of a reviewed plan

`~/.claude/skills/fanout-run-step/spawn.sh` (flags: `--help`) spawns one step's
sidecars. For each one it creates a worktree on the sidecar's branch and starts
a fresh `claude` session with the sidecar prompt in it. It defaults to the
lowest step that has not been spawned yet.

It has two modes, picked by whether `herdr-app` is on PATH.

**With the Herdr app**, it runs in a Herdr terminal (one with a `herdr.space` label): a worktree space
per unit, listed under the repo's space in the sidebar (when the main checkout
has one), made by Herdr's worktree dialog (`my-worktree`, opened through the
`worktree-request` mod) so the project's `projects.json` setup runs. Each unit
goes through herdr-app's `mods/worktree-request/worktree.sh`, which makes the
branch at the base ref and has the dialog check it out. Each new space is
shown, unless `--background`, which keeps the shown space (the dialogs still
show over it). Units go one at a time: the next dialog opens once the previous
checkout is complete. A unit whose dialog closed without creating anything
fails within ~15s and its branch is deleted, so rerunning with `--only`
retries it.

**Without it** (a remote machine with only Herdr's core), it needs just `hc`
and `claude`, and works with the app closed or offline. It makes each checkout
in the main checkout's `.claude/worktrees/`, runs `direnv allow` on its
`.envrc` if there is one, and starts Claude in a terminal of the core, labelled
so the app shows it as a new space. `projects.json` setup does not run. Spaces
always open in the background, so `--background` changes nothing. A unit that
fails leaves no branch or checkout, so rerunning with `--only` retries it.

- Pass `--model opus --effort medium --background` by default, unless the user
  asks for another model, effort, or a foreground launch.
- Dry-run first and show the table. `SKIP` rows are already spawned.
  Launch for real only once the user has given the go, which may already be
  in the request.
- Steps are sequential. Before spawning step N > 1, confirm step N−1 is done
  by the plan's own exit condition (merged is often not enough: deployed,
  migrated, a script run), then use `-B origin/master` after a fetch. If it
  is not done, say so and stop.
- Only code units have sidecars. A step's command and wait units are run
  from their rows in the plan's step table, not spawned, and the step is done
  only once they pass their checks too. A step with no sidecar is never
  spawned: hand over its commands from the plan instead.
- Uncommitted plans still work, because the sessions get absolute paths.
- Report the spawned branches and worktree paths. Each session opens its own MR.
- When you hand over the next step, give the script command, not the
  `/fanout-run-step` prompt, so the user can run it without a Claude turn:
  `! git fetch origin && ~/.claude/skills/fanout-run-step/spawn.sh <plan.md> --step N -B origin/master --model opus --effort medium --background`
  (add `--dry-run` to preview). The script does not check that the previous
  step is done, so tell the user to confirm that first.
- Only `spawn.sh` makes the worktrees, in both modes, so their setup runs.
  Never use `git worktree add`, create branches by hand, or start `claude`
  directly.

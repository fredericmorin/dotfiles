---
name: herdr-new
description: Start a fresh agent session (no history; Claude Code, Pi or another agent) in a new Herdr worktree space (a new branch, set up by the project's projects.json setup), with a new narrowly scoped prompt as its first message. Use when the user asks to start, spawn, or hand off a task to a new session in Herdr without forking this one; also for "/herdr-new -- prompt".
argument-hint: "[--agent claude|pi] [-b branch] [-B base-ref] [--no-fetch] [-n name] [-m model] [--effort level] [--background] [-- prompt...]"
---

# Start a fresh session in a new Herdr worktree

Runs herdr-app's `~/.config/herdr-app/mods/worktree-request/worktree.sh` with
`--fresh`. The new session sees only the prompt, never this conversation. It
opens in a new worktree of this session's repo, on a new branch from origin's
default branch (or `-B <base-ref>`), fetched first unless `--no-fetch`, as a
new space made by Herdr's worktree dialog, so the project's setup runs before
the agent starts. The agent is the one running this, unless `--agent` names
another (`claude`, `pi`): pass it only when the user asked for that agent.

1. **Prompt.** Use the prompt from the arguments verbatim. If the user asked
   you to write it, make it self-contained: the goal, the files and docs
   involved, what is already decided or ruled out, and how to verify.
2. **Name.** Use the given `-n`. If none was given, pick a short name
   (lowercase, dashes, ≤ 30 chars) that describes the prompt's task. It names
   the branch (unless `-b` is given), the Herdr tab and the session.
3. **Run** with the bash tool, passing everything through stdin so the prompt
   reaches the session verbatim. Options go before the first standalone `--`,
   the prompt after it. `--args-stdin` must be the script's only command-line
   argument, so `--fresh` goes in stdin.

   ```bash
   ~/.config/herdr-app/mods/worktree-request/worktree.sh --args-stdin 2>&1 <<'HERDR_NEW_ARGS_EOF'
   --fresh -n <name> [other options] -- <prompt>
   HERDR_NEW_ARGS_EOF
   ```

4. Relay in one or two lines: the agent, the branch, the worktree path, and the prompt. On
   failure, quote the error and suggest a fix; don't retry.

Never start an agent directly, with `hc run`, or after `git worktree add`; the
script has Herdr's worktree dialog make the checkout so the setup runs.

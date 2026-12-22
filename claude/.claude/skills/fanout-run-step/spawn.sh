#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat >&2 <<'USAGE'
usage: spawn.sh <plan.md> [--step N] [--only 1,3] [-B <base-ref>] [--fork] [--background] [--model <m>] [--effort <level>] [--dry-run]

Spawn one worktree + Claude session per sidecar prompt of one step of a fan-out plan, as a
Herdr worktree space per unit. With herdr-app on PATH, Herdr's worktree dialog makes each one,
so the project's setup runs. Without it (a machine with only Herdr's core, hc), this script makes
the checkout in the main checkout's .claude/worktrees and runs `direnv allow` on its .envrc.
  plan.md       the plan file; sidecars are <plan-stem>_step<N>.md (single unit)
                or <plan-stem>_step<N>_part<M>.md (one part of a parallel group) next to it
  --step        step number to spawn (default: the lowest step with a sidecar whose branch
                does not exist yet); steps are sequential, so spawn one step at a time
  --only        comma-separated part numbers within that step (default: all parts)
  -B, --base    base ref for the worktrees (default: current HEAD; for step > 1 pass the
                ref that already contains the previous step, e.g. origin/master)
  --fork        fork the current Claude session into each worktree instead of a fresh one
  --background  keep the shown space: each new worktree space opens without being shown
                (default: each is shown in turn, so the last one ends up on screen);
                without herdr-app they always open in the background
  --model      model for the spawned sessions (passed as claude --model, e.g. opus)
  --effort      effort level for the spawned sessions (passed as claude --effort, e.g. medium)
  --dry-run     print what would be spawned and exit
USAGE
  exit 2
}

PLAN="" STEP="" ONLY="" BASE="" FORK=0 DRY=0 BG=0 MODEL="" EFFORT=""
while [ $# -gt 0 ]; do
  case "$1" in
    --step) STEP="$2"; shift 2 ;;
    --model) MODEL="$2"; shift 2 ;;
    --effort) EFFORT="$2"; shift 2 ;;
    --only) ONLY="$2"; shift 2 ;;
    -B|--base) BASE="$2"; shift 2 ;;
    --fork) FORK=1; shift ;;
    --background) BG=1; shift ;;
    --dry-run) DRY=1; shift ;;
    -h|--help) usage ;;
    -*) usage ;;
    *) [ -z "$PLAN" ] || usage; PLAN="$1"; shift ;;
  esac
done
[ -n "$PLAN" ] && [ -f "$PLAN" ] || usage

# A Herdr terminal carries the herdr.space label.
HERDR_WORKTREE="$HOME/.config/herdr-app/mods/worktree-request/worktree.sh"
HERDR_SPACE=""
if [ -n "${HC_TERMINAL_ID:-}" ] && command -v hc >/dev/null 2>&1 && command -v jq >/dev/null 2>&1; then
  HERDR_SPACE=$(hc get "$HC_TERMINAL_ID" --json 2>/dev/null | jq -r '.labels["herdr.space"] // empty' 2>/dev/null || true)
fi

# Without the desktop app (a remote machine), Herdr's core is enough.
MODE=headless
if command -v herdr-app >/dev/null 2>&1; then MODE=app; fi

if [ "$DRY" -eq 0 ] && [ "$MODE" = headless ]; then
  command -v hc >/dev/null 2>&1 || { echo "error: neither herdr-app nor hc found on PATH" >&2; exit 1; }
  command -v claude >/dev/null 2>&1 || { echo "error: claude not found on PATH" >&2; exit 1; }
elif [ "$DRY" -eq 0 ]; then
  [ -n "$HERDR_SPACE" ] || { echo "error: run this inside a Herdr terminal (no herdr.space label)" >&2; exit 1; }
  [ -x "$HERDR_WORKTREE" ] || { echo "error: $HERDR_WORKTREE not found" >&2; exit 1; }
fi

git rev-parse --show-toplevel >/dev/null 2>&1 || {
  echo "error: not inside a git checkout" >&2
  exit 1
}

PLAN_ABS=$(cd "$(dirname "$PLAN")" && pwd)/$(basename "$PLAN")
PLAN_DIR=$(dirname "$PLAN_ABS")
STEM=$(basename "$PLAN_ABS" .md)
REPO_ROOT=$(git rev-parse --show-toplevel)
[ -n "$BASE" ] || BASE=$(git rev-parse HEAD)
BASE_SHA=$(git rev-parse --verify "$BASE^{commit}")

SID=""
if [ "$FORK" -eq 1 ]; then
  CFG="${CLAUDE_CONFIG_DIR:-$HOME/.claude}"
  if [ -n "${CLAUDE_PID:-}" ] && [ -r "$CFG/sessions/$CLAUDE_PID.json" ]; then
    SID=$(sed -n 's/.*"sessionId":"\([^"]*\)".*/\1/p' "$CFG/sessions/$CLAUDE_PID.json" | head -n 1)
  fi
  [ -n "$SID" ] || SID="${CLAUDE_CODE_SESSION_ID:-}"
  [ -n "$SID" ] || { echo "error: --fork needs a Claude session id (run inside Claude Code)" >&2; exit 1; }
fi

rel() { case "$1" in "$REPO_ROOT"/*) echo "${1#"$REPO_ROOT"/}" ;; *) echo "" ;; esac; }
committed() { [ -n "$1" ] && git cat-file -e "$BASE_SHA:$1" 2>/dev/null; }
step_of() { basename "$1" .md | sed -n 's/.*_step\([0-9][0-9]*\)\(_part[0-9][0-9]*\)*$/\1/p'; }
part_of() { basename "$1" .md | sed -n 's/.*_step[0-9][0-9]*_part\([0-9][0-9]*\)$/\1/p'; }
branch_of() {
  local b
  b=$(sed -n 's/^Branch: *`\([^`]*\)`.*/\1/p' "$1" | head -n 1)
  [ -n "$b" ] || b="${STEM}_step$(step_of "$1")$(part_of "$1" | sed 's/^./_part&/')"
  echo "$b"
}

# Herdr: herdr-app's worktree.sh makes the branch at the base, has Herdr's worktree dialog make
# the checkout (so the project's setup runs) and waits for it, deleting the branch when nothing
# came of it, so a rerun retries the unit. Returns once the checkout is complete, so the next
# unit's dialog doesn't open (and load slowly) while this one's checkout runs. Prints the
# checkout's path, or why it failed.
herdr_spawn() {
  local branch="$1" prompt_file="$2" out
  # The base is already a commit, fetched by whoever ran this: no fetch per unit.
  local opts=(--no-fetch -C "$REPO_ROOT" -b "$branch" -B "$BASE_SHA" -n "$branch")
  [ "$FORK" -eq 1 ] || opts+=(--fresh)
  [ "$BG" -eq 0 ] || opts+=(--background)
  [ -z "$MODEL" ] || opts+=(-m "$MODEL")
  [ -z "$EFFORT" ] || opts+=(--effort "$EFFORT")
  if ! out=$("$HERDR_WORKTREE" "${opts[@]}" -- "$(cat "$prompt_file")" 2>&1); then
    printf '%s\n' "$out" | tail -n 1
    return 1
  fi
  printf '%s\n' "$out" | sed -n 's/^worktree: *//p'
}

# PATH as it was before direnv loaded the caller's folder. With the main checkout's bin/ still on
# it, that bin/claude and the new checkout's would each find the other and loop forever.
path_without_direnv() {
  (
    cd / || exit 1
    if command -v direnv >/dev/null 2>&1; then eval "$(direnv export bash 2>/dev/null)"; fi
    printf '%s' "$PATH"
  )
}

new_id() { od -An -N16 -tx1 /dev/urandom | tr -d ' \n'; }

# Headless: makes the checkout here and starts Claude in a terminal of Herdr's core, labelled with
# new space and tab ids, which the app shows as a new space. Prints the checkout's path, or why it
# failed; a failure leaves no branch or checkout, so a rerun retries the unit.
headless_spawn() {
  local branch="$1" prompt_file="$2" main path out
  main=$(git worktree list --porcelain | sed -n '1s/^worktree //p')
  path="$main/.claude/worktrees/$(printf '%s' "$branch" | tr / -)"

  if ! out=$(git worktree add -b "$branch" "$path" "$BASE_SHA" 2>&1); then
    git branch -D "$branch" >/dev/null 2>&1
    printf '%s\n' "$out" | tail -n 1
    return 1
  fi
  if [ -f "$path/.envrc" ] && ! out=$(direnv allow "$path/.envrc" 2>&1); then
    headless_undo "$branch" "$path"
    printf 'direnv allow failed: %s\n' "$(printf '%s\n' "$out" | tail -n 1)"
    return 1
  fi

  # hc starts it with the core's environment, not this one's.
  local cmd=(env "PATH=$(path_without_direnv)")
  [ -z "${CLAUDE_CONFIG_DIR:-}" ] || cmd+=("CLAUDE_CONFIG_DIR=$CLAUDE_CONFIG_DIR")
  # Loads the checkout's .envrc, e.g. a repo's bin/claude. bash, not sh: direnv's output uses $'...'.
  # shellcheck disable=SC2016 # expanded by that bash
  cmd+=(bash -c 'if command -v direnv >/dev/null; then eval "$(direnv export bash)"; fi; exec "$@"' bash claude)
  [ -z "$SID" ] || cmd+=(--resume "$SID" --fork-session)
  [ -z "$MODEL" ] || cmd+=(--model "$MODEL")
  [ -z "$EFFORT" ] || cmd+=(--effort "$EFFORT")
  # `--` keeps a prompt that starts with "-" from being read as an option.
  cmd+=(--name "$branch" -- "$(cat "$prompt_file")")

  if ! out=$(hc run --bg --keep --no-parent --cwd "$path" \
      --label "herdr.space=sp$(new_id)" --label "herdr.tab=tb$(new_id)" -- "${cmd[@]}" 2>&1); then
    headless_undo "$branch" "$path"
    printf 'hc run failed: %s\n' "$(printf '%s\n' "$out" | tail -n 1)"
    return 1
  fi
  printf '%s\n' "$path"
}

headless_undo() {
  git worktree remove --force "$2" >/dev/null 2>&1
  git branch -D "$1" >/dev/null 2>&1
}

PLAN_REL=$(rel "$PLAN_ABS")
PROMPT_DIR="${XDG_CACHE_HOME:-$HOME/.cache}/fanout-run-step/$STEM"
mkdir -p "$PROMPT_DIR"

SIDECARS=()
while IFS= read -r f; do
  [ -n "$f" ] && [ -n "$(step_of "$f")" ] && SIDECARS+=("$f")
done < <(ls "$PLAN_DIR/${STEM}"_step*.md 2>/dev/null | sort -V)
[ "${#SIDECARS[@]}" -gt 0 ] || { echo "error: no sidecars matching ${STEM}_step<N>[_part<M>].md in $PLAN_DIR" >&2; exit 1; }

if [ -z "$STEP" ]; then
  for SC in "${SIDECARS[@]}"; do
    git show-ref --verify --quiet "refs/heads/$(branch_of "$SC")" && continue
    STEP=$(step_of "$SC"); break
  done
  [ -n "$STEP" ] || { echo "error: every sidecar's branch already exists; pass --step N to respawn one" >&2; exit 1; }
fi

wanted() {
  [ -z "$ONLY" ] && return 0
  case ",$ONLY," in *",$1,"*) return 0 ;; *) return 1 ;; esac
}

echo "step: $STEP"
printf '%-6s %-6s %-40s %-12s %s\n' STEP PART BRANCH ACTION SIDECAR
FAILED=0 SEEN=0
for SC in "${SIDECARS[@]}"; do
  S=$(step_of "$SC"); P=$(part_of "$SC")
  [ "$S" = "$STEP" ] || continue
  wanted "${P:-1}" || continue
  SEEN=1
  BRANCH=$(branch_of "$SC")
  TITLE=$(sed -n '1s/^# *//p' "$SC")
  if ! grep -q '^## Prompt' "$SC"; then
    printf '%-6s %-6s %-40s %-12s %s\n' "$S" "${P:--}" "$BRANCH" "SKIP" "$SC (no '## Prompt' heading)"
    FAILED=1; continue
  fi
  if git show-ref --verify --quiet "refs/heads/$BRANCH"; then
    printf '%-6s %-6s %-40s %-12s %s\n' "$S" "${P:--}" "$BRANCH" "SKIP" "$SC (branch exists)"
    FAILED=1; continue
  fi

  SC_REL=$(rel "$SC")
  PROMPT_FILE="$PROMPT_DIR/${BRANCH//\//-}.md"
  {
    echo "You are working one unit of a fan-out plan — step $S${P:+, part $P} — on branch \`$BRANCH\` in its own git worktree."
    echo "Unit: $TITLE"
    if committed "$PLAN_REL" && committed "$SC_REL"; then
      echo "Plan: \`$PLAN_REL\`. This unit's sidecar: \`$SC_REL\`."
    else
      echo "The plan files are not committed on this branch's base, so read them from the source checkout:"
      echo "Plan: \`$PLAN_ABS\`. This unit's sidecar: \`$SC\`."
    fi
    if [ -n "$P" ]; then
      echo "Other parts of step $S run in parallel: sessions on their own branches, and any command parts the user runs (see the plan's step table). Expect mechanical rebase conflicts in the shared files the plan names."
    fi
    echo
    echo "Follow the prompt below. When the work is done and verified, open the MR with the commit-and-open-mr skill."
    echo
    echo "---"
    echo
    sed -n '/^## Prompt/,$p' "$SC" | sed '1d'
  } > "$PROMPT_FILE"

  if [ "$DRY" -eq 1 ]; then
    printf '%-6s %-6s %-40s %-12s %s\n' "$S" "${P:--}" "$BRANCH" "DRY-RUN" "$SC"
    continue
  fi

  SPAWNED=1
  if [ "$MODE" = app ]; then
    WT_PATH=$(herdr_spawn "$BRANCH" "$PROMPT_FILE") || SPAWNED=0
  else
    WT_PATH=$(headless_spawn "$BRANCH" "$PROMPT_FILE") || SPAWNED=0
  fi
  if [ "$SPAWNED" -eq 0 ]; then
    printf '%-6s %-6s %-40s %-12s %s\n' "$S" "${P:--}" "$BRANCH" "FAILED" "$WT_PATH"
    FAILED=1; continue
  fi
  printf '%-6s %-6s %-40s %-12s %s\n' "$S" "${P:--}" "$BRANCH" "SPAWNED" "$WT_PATH (in its own worktree space)"
done
[ "$SEEN" -eq 1 ] || { echo "error: no sidecar for step $STEP${ONLY:+ with parts $ONLY} (command and wait units are run from the plan's step table, not spawned)" >&2; exit 1; }

echo
echo "base: $BASE_SHA${SID:+  (forked from session $SID)}"
echo "prompts: $PROMPT_DIR"
exit $FAILED

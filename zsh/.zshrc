# shellcheck shell=bash

echo "Loading /Users/fred/.zshrc"

# colored terminal
export CLICOLOR=1
export TERM=xterm-256color

# enable history
export HISTFILE=~/.zsh_history
export HISTSIZE=10000
export SAVEHIST=10000
setopt APPEND_HISTORY
setopt HIST_IGNORE_SPACE  # same as bash
setopt HIST_IGNORE_DUPS
setopt EXTENDED_HISTORY  # save timestamp
setopt SHARE_HISTORY  # save immediately and sync other zsh
history() { fc -lim "*$**" 1; }

# https://scriptingosx.com/2019/07/moving-to-zsh-06-customizing-the-zsh-prompt/
export PROMPT='%(?.%F{green}√.%F{red}?%?)%f %B%F{240}%~%f%b $ '
# prompt
setopt PROMPT_SUBST
show_virtual_env() {
    if [[ -n "$VIRTUAL_ENV" && -n "$DIRENV_DIR" ]]; then
        echo -n "$VIRTUAL_ENV_PROMPT"
    fi
}
export PS1='$(show_virtual_env)'$PS1

alias ghub='open /Applications/lghub.app/Contents/MacOS/lghub_agent.app; open /Applications/lghub.app/Contents/MacOS/lghub_updater.app; open /Applications/lghub.app'
# shellcheck disable=SC2142
alias ghub-kill='sudo kill $(ps aux | grep lghub | grep -v grep | awk '\''{print $2}'\'');'
alias fix-cmd-space='killall "Siri AI"'

# workflow
export DOCKER_SCOUT_DISABLE=true
export DOCKER_SCOUT_DISABLE_RECOMMENDATIONS=true
export PI_OFFLINE=1  # pi: no startup calls to pi.dev
alias grep='grep --color=auto'
alias l='ls -la --color'
alias tailscale='/Applications/Tailscale.app/Contents/MacOS/Tailscale'
alias tss='tailscale status'
alias gs='git st'
alias gl='git l'
alias gd='git diff'
alias gr='git br'
alias grg='git br -vv | grep gone'
alias gg='git gui'
alias gk='gitk --all'
alias whatsup='watch -n 0.2 -x bash -c "pstree -p $$"'
alias mossh='mosh --predict=experimental'
# shellcheck disable=SC2154
alias docker-arch-ps='for i in `docker ps --format "{{.Image}}"` ; do docker image inspect $i --format "$i -> {{.Architecture}} : {{.Os}}" ;done'
alias dops='docker container ls -a --format "table {{.ID}}\t{{.Names}}\t{{.Image}}\t{{.Status}}\t{{.Ports}}"'
dost() {
  local stats
  stats=$(docker stats --no-stream --format '{{.Name}}\t{{.CPUPerc}}\t{{.MemUsage}}')
  {
    printf 'CONTAINER ID\tNAMES\tIMAGE\tSTATUS\tPORTS\tCPU %%\tMEM USAGE / LIMIT\n'
    docker container ls -a --format '{{.ID}}\t{{.Names}}\t{{.Image}}\t{{.Status}}\t{{.Ports}}' |
      awk -F'\t' -v OFS='\t' '
        NR == FNR { stats[$1] = $2 OFS $3; next }
        {
          sub(/.*\//, "", $3)
          if ($5 == "") $5 = "-"
          print $0, stats[$2]
        }
      ' <(print -r -- "$stats") -
  } | column -t -s $'\t'
}
pwgen() {
  local length=${1:-"14"}
  cat /dev/urandom | LC_ALL=C tr -dc A-Za-z0-9@~#_- | head -c "$length" && echo
}
grgd() {
	gone_branches=$(git branch -vv | grep ': gone]' | grep -ve "^[+*] " | awk '{print $1}')
	if [[ -z "$gone_branches" ]]; then
		echo "No branches to delete."
		return
	fi
	echo "$gone_branches" | xargs git branch -D
}
claude-spell() {
  setopt localoptions
  set -x
  claude -p --model haiku "Spell check and correct this text. Output only the corrected text, nothing else: $*" | tee >(pbcopy)
}
with-claude-vault() {
  local t
  t=$(security find-generic-password -a "$USER" -s op-agent-service-account -w) || return 1
  OP_SERVICE_ACCOUNT_TOKEN=$t "$@"
}


# uv tools install path. added first -> lowest priority
# export path=("$HOME/.local/bin" $path)
export PATH="$HOME/.local/bin:${PATH}"

## brew
[ -e /opt/homebrew/bin/brew ] && eval "$(/opt/homebrew/bin/brew shellenv zsh)"

## pyenv - manage installed python versions
# dep: brew install pyenv
if [[ -z $_PYENV_INIT_DONE ]]; then
  export _PYENV_INIT_DONE=1
  export PYENV_ROOT="$HOME/.pyenv"
  [[ -d $PYENV_ROOT/bin ]] && export PATH="$PYENV_ROOT/bin:$PATH"
  # type pyenv >/dev/null && eval "$(pyenv init - zsh)"
  # type pyenv >/dev/null && eval "$(pyenv init - zsh --no-rehash)"
  if [[ -d $PYENV_ROOT/bin ]]; then
    export PATH="$PYENV_ROOT/bin:$PYENV_ROOT/shims:$PATH"
    # lazyload pyenv
    pyenv() {
      unfunction pyenv
      eval "$(command pyenv init - zsh)"
      pyenv "$@"
    }
  fi
fi

## run .envrc file upon cd
# dep: brew install direnv
type direnv >/dev/null && eval "$(direnv hook zsh)"

## Load extra stuff if available
# shellcheck disable=SC1091
[ -e "$HOME/.zshrc.work" ] && source "$HOME/.zshrc.work"
# shellcheck disable=SC1091
[ -e "$HOME/.zshrc.extra" ] && source "$HOME/.zshrc.extra"

autoload -Uz compinit
# Regenerate completions dump at most once per day; otherwise load from cache.
if [[ -n $(find ~/.zcompdump -mmin +1440 2>/dev/null) ]]; then
  compinit
else
  compinit -C
fi

## deja command prediction
# bin to shift+tab instead of arrow right
export DEJA_ACCEPT_KEY='^[[Z' DEJA_CYCLE_KEY=
type deja >/dev/null && eval "$(deja init zsh)"

## iTerm2 shell integration (marks, cwd reporting, ...)
# https://iterm2.com/documentation-shell-integration.html
# vendored from https://iterm2.com/shell_integration/zsh
# shellcheck disable=SC1091
[ -e "$HOME/.iterm2_shell_integration.zsh" ] && source "$HOME/.iterm2_shell_integration.zsh"

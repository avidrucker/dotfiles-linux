# ~/dotfiles/bash/aliases.sh — sourced by .bashrc.local

# ls / eza
if command -v eza >/dev/null 2>&1; then
  alias ls='eza --group-directories-first'
  alias ll='eza -lh --group-directories-first --git'
  alias la='eza -lah --group-directories-first --git'
  alias lt='eza --tree --level=2'
else
  alias ll='ls -lh --group-directories-first'
  alias la='ls -lah --group-directories-first'
fi

# cat -> bat (still allows piping; bat detects no-tty automatically)
command -v bat >/dev/null 2>&1 && alias cat='bat --paging=never --style=plain'

# safer rm/cp/mv prompts
alias rm='rm -i'
alias cp='cp -i'
alias mv='mv -i'

# git shortcuts
alias gs='git status'
alias gd='git diff'
alias gdc='git diff --cached'
alias gl='git log --oneline --graph --decorate -20'
alias gco='git checkout'
alias gb='git branch'
alias gp='git pull --rebase'

# misc
alias ..='cd ..'
alias ...='cd ../..'
alias ....='cd ../../..'
alias mkdir='mkdir -p'
alias grep='grep --color=auto'

# clip — copy stdin to the X11 clipboard and report char count.
# Usage:  clip < file.md      or      some-command | clip
# Defined as a function (not an alias) so it can echo after copying.
clip() {
  command -v xclip >/dev/null 2>&1 || { echo "clip: xclip not installed" >&2; return 1; }
  local n
  n=$(tee >(xclip -selection clipboard) | wc -m)
  echo "copied $((n)) chars"
}

# pgdev — control the on-demand dockerized Postgres (see install.sh 'postgres').
# The container is created STOPPED; nothing runs until `pgdev up`.
#   pgdev up | down | psql [args…] | status
# DATABASE_URL=postgres://postgres:postgres@localhost:5432/statecharts_dev
pgdev() {
  command -v docker >/dev/null 2>&1 || { echo "pgdev: docker not installed" >&2; return 1; }
  local c=pgdev
  case "${1:-status}" in
    up)     docker start "$c" && echo "pgdev: up → postgres://postgres:postgres@localhost:5432 (list dbs: pgdev psql -l)" ;;
    down)   docker stop "$c" ;;
    psql)   shift; docker exec -it "$c" psql -U postgres "$@" ;;
    status) docker ps -a --filter "name=^${c}$" --format 'pgdev: {{.Status}}' 2>/dev/null | grep . \
              || echo "pgdev: no container — run ./install.sh postgres" ;;
    *)      echo "usage: pgdev [up|down|psql|status]" ;;
  esac
}

# dotfiles bootstrap from any cwd. Forwards args, so `dotfiles fonts`,
# `dotfiles claude repos`, etc. all work. The script self-locates via
# BASH_SOURCE, so this works regardless of where it's invoked from.
alias dotfiles="$HOME/dotfiles/install.sh"

# tab-rename TITLE: set the terminal tab's title. Ported from the Mac's `rename`
# function; Avi asked for the name `tab-rename` here, where `rename` is the Perl
# file renamer (/usr/bin/rename). Inside tmux the escape sets the pane title, and
# tmux/.tmux.conf (set-titles on, '#T') passes it to the tab. A program that sets
# its own title afterwards, such as Claude Code, replaces it.
tab-rename() { printf '\e]0;%s\a' "$*"; }

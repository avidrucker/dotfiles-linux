# Bash port of ~/.config/zsh/claude-resume-name.zsh, for the Linux machine.
#
# Wraps `claude` so that, after an interactive session exits, a second resume
# command naming the session by its /rename title prints below Claude's own hint.
# Claude 2.1.299 dropped the name from its exit hint so that a pasted line cannot
# run shell code hidden in a session name. This wrapper keeps that guarantee: the
# name is single-quoted, and a name with control characters or a leading dash is
# not printed.
#
# Load it from ~/.bashrc:  source ~/.config/bash/claude-resume-name.bash

# The code below is bash-only; other shells skip the file.
[[ -n $BASH_VERSION ]] || return 0

# Prints the by-name resume command for the session recorded in snapshot file $1,
# a copy of ~/.claude/sessions/<pid>.json. Prints nothing when the session has no name.
_claude_resume_name_hint() {
  local snap=$1 sid name restore_nullglob
  local -a transcripts
  sid=$(jq -r '.sessionId // empty' "$snap" 2>/dev/null)
  [[ $sid =~ ^[0-9a-f-]{36}$ ]] || return 0
  # The transcript holds every /rename; the snapshot can be up to a second old.
  restore_nullglob=$(shopt -p nullglob)
  shopt -s nullglob
  transcripts=( ~/.claude/projects/*/"$sid".jsonl )
  eval "$restore_nullglob"
  if (( ${#transcripts[@]} )); then
    name=$(grep -h '"type":"custom-title"' "${transcripts[@]}" | tail -n 1 | jq -r '.customTitle // empty' 2>/dev/null)
  fi
  [[ -z $name ]] && name=$(jq -r 'select(.nameSource == "user") | .name // empty' "$snap" 2>/dev/null)
  [[ -n $name && $name != *[[:cntrl:]]* && $name != -* ]] || return 0
  # Single-quote the name; each ' inside it becomes '\''.
  local quoted="'${name//\'/\'\\\'\'}'"
  printf '%s\n' "Resume this session by name with:"
  printf '%s\n' "claude --resume $quoted"
}

claude() {
  # Pipes, `claude -p` and Claude's own Bash tool pass straight through.
  if [[ ! -t 0 || ! -t 1 ]] || ! command -v jq >/dev/null || ! command -v pgrep >/dev/null; then
    command claude "$@"
    return
  fi

  local shell_pid=$$ snap
  snap=$(mktemp -t claude-session.XXXXXX) || { command claude "$@"; return; }

  # Claude deletes ~/.claude/sessions/<pid>.json when it exits, so a background
  # loop copies it each second while Claude runs. /clear changes the session ID,
  # so the last copy is the one that counts.
  # The loop starts inside a command substitution, which is not an interactive
  # shell, so bash prints no "[1] <pid>" line for it and no "Done" line when it
  # ends (zsh's `&!` does the same). The substitution returns the loop's PID.
  local watcher
  watcher=$(
    (
      pid=""
      while kill -0 "$shell_pid" 2>/dev/null; do
        [[ -z $pid ]] && pid=$(pgrep -n -P "$shell_pid" -x claude)
        if [[ -n $pid ]]; then
          kill -0 "$pid" 2>/dev/null || break
          [[ -r ~/.claude/sessions/$pid.json ]] && cp -f ~/.claude/sessions/"$pid".json "$snap.tmp" && mv -f "$snap.tmp" "$snap"
        fi
        sleep 1
      done
    ) >/dev/null 2>&1 &
    echo $!
  )

  command claude "$@"
  local exit_code=$?

  kill "$watcher" 2>/dev/null
  _claude_resume_name_hint "$snap"
  rm -f "$snap" "$snap.tmp"
  return $exit_code
}

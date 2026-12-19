# ~/dotfiles/bash/modern-tips.sh
# Nudges toward modern CLI alternatives (rg, fd, zoxide, eza, etc.) when you
# use legacy commands. Hooks into bash-preexec; tips are rate-limited (default
# once/day per command) and only fire if the modern tool is actually installed.
#
# Controls:
#   MODERN_TIPS_DISABLE=1      suppress all tips in this shell
#   MODERN_TIPS_INTERVAL=N     seconds between repeats of the same tip (0 = always)
#   modern-tips [list|reset|on|off]   user-facing CLI

MODERN_TIPS_CACHE="${XDG_CACHE_HOME:-$HOME/.cache}/modern-tips"
MODERN_TIPS_INTERVAL="${MODERN_TIPS_INTERVAL:-86400}"
mkdir -p "$MODERN_TIPS_CACHE" 2>/dev/null

# Legacy command -> "modern-tool|message". Tip fires only if modern-tool is on PATH.
declare -gA __MODERN_TIPS=(
  [grep]="rg|try \`rg\` (ripgrep) — faster grep, respects .gitignore"
  [find]="fd|try \`fd\` — friendlier, faster find with sane defaults"
  [cd]="zoxide|try \`z <name>\` (zoxide) — frecency-based directory jumper"
  [tree]="eza|try \`eza --tree --level=2\` — richer tree view (or \`broot\`)"
  [du]="dust|try \`dust\` — visual, intuitive disk-usage"
  [ps]="procs|try \`procs\` — colored, tree-aware ps replacement"
  [top]="btop|try \`btop\` — modern resource monitor"
  [htop]="btop|try \`btop\` — richer than htop (gpu, net, processes)"
  [man]="tldr|try \`tldr <cmd>\` for practical example-driven help"
  [diff]="delta|try \`delta\` — syntax-highlighted side-by-side diff"
  [df]="duf|try \`duf\` — friendlier df with colors and units"
  [curl]="xh|try \`xh\` — ergonomic HTTP client (httpie-compatible, faster)"
  [http]="xh|try \`xh\` — same surface as httpie but a single static binary"
  [ls]="eza|try \`eza\` — modern ls with colors, icons, git status"
  [cat]="bat|try \`bat\` — syntax-highlighted cat with paging"
  [dig]="dog|try \`dog\` — colorful, JSON-capable dig replacement"
  [ping]="gping|try \`gping\` — ping with a live latency graph"
)

__modern_tips_alias_uses() {
  # 0 if `alias $1` exists and its expansion mentions $2
  local exp
  exp=$(alias "$1" 2>/dev/null) || return 1
  [[ "$exp" == *"$2"* ]]
}

__modern_tips_should_show() {
  local cmd="$1"
  [ "${MODERN_TIPS_INTERVAL:-0}" -le 0 ] && return 0
  local stamp="$MODERN_TIPS_CACHE/$cmd"
  [ ! -f "$stamp" ] && return 0
  local now last
  now=$(date +%s)
  last=$(stat -c %Y "$stamp" 2>/dev/null || echo 0)
  (( now - last >= MODERN_TIPS_INTERVAL ))
}

__modern_tips_preexec() {
  [ -n "$MODERN_TIPS_DISABLE" ] && return
  [ -z "$1" ] && return
  # First word that isn't a VAR=value assignment
  local cmd
  cmd=$(awk '{ for (i=1;i<=NF;i++) if ($i !~ /=/) { print $i; exit } }' <<<"$1")
  cmd=${cmd##*/}
  [ -z "$cmd" ] && return            # assignment-only / empty command — nothing to tip
  local entry=${__MODERN_TIPS[$cmd]}
  [ -z "$entry" ] && return
  local tool=${entry%%|*}
  local msg=${entry#*|}
  command -v "$tool" >/dev/null 2>&1 || return
  __modern_tips_alias_uses "$cmd" "$tool" && return
  __modern_tips_should_show "$cmd" || return
  printf '\033[2;33m💡 tip: %s\033[0m\n' "$msg" >&2
  : > "$MODERN_TIPS_CACHE/$cmd"
}

modern-tips() {
  case "${1:-list}" in
    list)
      local k entry tool present
      for k in "${!__MODERN_TIPS[@]}"; do
        entry=${__MODERN_TIPS[$k]}
        tool=${entry%%|*}
        if command -v "$tool" >/dev/null 2>&1; then present="✓"; else present="✗"; fi
        printf '  %-6s → %-8s [%s]\n' "$k" "$tool" "$present"
      done | sort
      echo
      echo "  ✓ = modern tool installed (tips will fire); ✗ = not installed (skipped)"
      ;;
    reset)
      rm -f "$MODERN_TIPS_CACHE"/* 2>/dev/null
      echo "modern-tips: rate-limit cache cleared"
      ;;
    off) export MODERN_TIPS_DISABLE=1; echo "modern-tips: disabled for this shell" ;;
    on)  unset MODERN_TIPS_DISABLE;    echo "modern-tips: enabled" ;;
    *)   echo "usage: modern-tips [list|reset|on|off]" ;;
  esac
}

# Register the hook iff bash-preexec is loaded.
if declare -p preexec_functions >/dev/null 2>&1; then
  preexec_functions+=(__modern_tips_preexec)
fi

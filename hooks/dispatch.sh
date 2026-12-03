#!/bin/sh
set -eu
name=$1; shift
root='C:/cdsc-pii-guard'
# The last effective value is ours; the preceding value is the original path.
paths=$(git config --type=path --get-all core.hooksPath) || exit 2
last=$(printf '%s\n' "$paths" | tail -n 1)
[ "$last" = "$root/hooks" ] || { echo '[CDSC] Unexpected hook configuration.' >&2; exit 2; }
previous=$(printf '%s\n' "$paths" | sed '$d' | tail -n 1)
if [ -z "$previous" ]; then
  previous=$(git rev-parse --path-format=absolute --git-common-dir)/hooks
fi
# Git expands tilde in configured paths; use Git's path conversion for that case.
case "$previous" in '~/'*) previous="$HOME/${previous#\~/}";; esac
old="$previous/$name"
if [ -f "$old" ] && [ "$old" -ef "$root/hooks/$name" ]; then
  echo '[CDSC] Recursive hook configuration.' >&2; exit 2
fi
run_old() { if [ -f "$old" ] && [ -x "$old" ]; then "$old" "$@"; fi; }
run_guard() {
  if [ ! -f "$root/active.txt" ] || [ ! -f "$root/run-guard.ps1" ]; then
    echo '[CDSC] BLOCKED: run CDSC-PII-Guard.bat to repair.' >&2; return 2
  fi
  powershell.exe -NoProfile -NonInteractive -File "$root/run-guard.ps1" "$@"
}
case "$name" in
 pre-push)
   tmp=$(mktemp); trap 'rm -f "$tmp"' EXIT; cat > "$tmp"
   run_old "$@" < "$tmp"
   run_guard push "$(cygpath -w "$tmp")";;
 pre-commit|pre-merge-commit|pre-applypatch)
   run_old "$@"; run_guard staged;;
 commit-msg)
   run_old "$@"; run_guard message "$1";;
 applypatch-msg)
   run_old "$@"; run_guard message "$1";;
 *) run_old "$@";;
esac

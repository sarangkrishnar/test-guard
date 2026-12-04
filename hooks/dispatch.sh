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
run_old() { if [ -f "$old" ] && [ -x "$old" ]; then "$old" "$@" || { rc=$?; echo "[CDSC] Existing hook failed; PII scan not run." >&2; return "$rc"; }; fi; }
run_guard() {
  [ -f "$root/active.txt" ] && [ -f "$root/rscript.txt" ] || { echo '[CDSC] BLOCKED: repair guard.' >&2; return 2; }
  active=$(cat "$root/active.txt")
  case "$active" in ''|*[!0-9a-f]*) return 2;; esac
  [ "${#active}" -eq 40 ] || return 2
  release="$root/releases/$active"
  r=$(cat "$root/rscript.txt")
  [ -f "$release/engine/run.R" ] && [ -f "$r" ] || { echo '[CDSC] BLOCKED: repair guard.' >&2; return 2; }
  [ -f "$root/r-user.txt" ] || { echo "[CDSC] BLOCKED: repair R user configuration." >&2; return 2; }
  R_USER=$(cat "$root/r-user.txt"); export R_USER
  "$r" --vanilla "$release/engine/run.R" "$root" "$release" "$@"
}
case "$name" in
 pre-push)
   tmp=$(mktemp); trap 'rm -f "$tmp"' EXIT; cat > "$tmp"
   run_old "$@" < "$tmp"
   run_guard push "$(cygpath -w "$tmp")";;
 pre-commit)
   run_old "$@"; run_guard staged;;
 commit-msg)
   run_old "$@"; run_guard message "$1";;
 *) run_old "$@";;
esac

# shellcheck shell=bash
# quiet_name and quiet_keep come from devenv.nix, in front of this file.
# shellcheck disable=SC2154
# quiet: put in front of a script by devenv.nix, which sets quiet_name
# and quiet_keep first. When stdout is no terminal (an agent, a pipe, a
# git hook) the script's progress is noise: it goes to a log file, and
# only the result is printed. On a failure the error lines and the end
# of the log are printed too. A terminal sees everything, as before;
# ORG_VERBOSE=1 gives that everywhere.
if [ ! -t 1 ] && [ -z "${ORG_VERBOSE:-}" ] && [ -z "${ORG_QUIET_INNER:-}" ]; then
  quiet_log=${DEVENV_STATE:-$PWD/.devenv/state}/$quiet_name.log
  mkdir -p "$(dirname "$quiet_log")"
  quiet_status=0
  ORG_QUIET_INNER=1 "$0" "$@" >"$quiet_log" 2>&1 || quiet_status=$?
  if [ "$quiet_status" -eq 0 ]; then
    grep -E "$quiet_keep" "$quiet_log" | tail -n 20 || true
    echo "$quiet_name: passed (full output: $quiet_log)"
  else
    # The whole output when it is short, or else the error lines and the end.
    quiet_body=$(grep -vE '^(•|✓) Running devenv:' "$quiet_log" || true)
    if [ "$(printf '%s\n' "$quiet_body" | wc -l)" -le 150 ]; then
      printf '%s\n' "$quiet_body"
    else
      printf '%s\n' "$quiet_body" | grep -nE 'error:|ERRO|❌|FAILED' | head -n 30 || true
      echo "--- the last 80 lines of $quiet_log"
      printf '%s\n' "$quiet_body" | tail -n 80
    fi
    echo "$quiet_name: FAILED with exit $quiet_status (full output: $quiet_log)"
  fi
  exit "$quiet_status"
fi

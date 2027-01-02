: "${HO_TESTS_DIR:?start this file with tests/run.sh t_kill_guard.sh}"
# home#186: every signal the engine and the tests send goes through one checked helper. A plain
# "k""ill <value>" treats 0 as the caller's own process group, a negative value as a process
# group and -1 as every process of the user, so one bad PID from a record or a PID file is
# enough to reach processes that are not the test's. This file starts no process that it
# signals: it reads the source, and it calls the helpers with "k""ill" replaced by a function
# that only prints what it would send.
# HO_KILL_GUARD_ROOT=<plugin folder> checks another tree (the guard must fail on the old one).
root=${HO_KILL_GUARD_ROOT:-$HO_PLUGIN_ROOT}
w=k""ill

# ---- 1. static: no raw signal call outside the helpers ----
# A line counts when the word is a command (not part of a name such as "hard-stop-$w" or
# "$w-pane"), once every "$w -0" (a liveness read, which sends nothing) is taken out. Allowed:
# a whole-line comment, a line marked "# $w-guard: <reason>" (the helper bodies, a fake that
# ends itself), and the lines listed below with their reason.
allowed='lib/sessions.sh	trap "t=1; '$w' -TERM $c 2>/dev/null" TERM HUP; wait "$c"; rc=$?; n=0; while [ "$t" = 1 ] && [ "$n" -lt 10 ] && '$w' -0 "$c" 2>/dev/null; do sleep 0.1; n=$((n + 1)); done; [ "$t" = 0 ] || ! '$w' -0 "$c" 2>/dev/null || '$w' -KILL "$c" 2>/dev/null; if	the generated launcher passes TERM on to its own job $c (set by $! just before), then KILL to that job alone
tests/t_sessions_close.sh	p[k]ill|'$w'[a]ll|p[g]rep	the text of a grep, not a call'
raw=$(cd "$root" && {
  find lib bin hooks tests tools -type f \( -name '*.sh' -o -path 'bin/*' -o -path 'tests/fake-bin/*' \) 2>/dev/null | sort | while IFS= read -r f; do
    awk -v f="$f" -v w="$w" '
      /^[[:space:]]*#/ { next }
      index($0, "# " w "-guard:") { next }
      {
        line = $0
        gsub(w " -0", "", line)
        if (line ~ ("(^|[^-A-Za-z_])" w "([^-A-Za-z_]|$)")) printf "%s\t%d\t%s\n", f, NR, $0
      }' "$f"
  done
} | while IFS=$'\t' read -r f n text; do
  ok_line=0
  while IFS=$'\t' read -r af apat _; do
    [ "$f" = "$af" ] || continue
    case $text in (*"$apat"*) ok_line=1 ;; esac
  done <<EOF_ALLOWED
$allowed
EOF_ALLOWED
  [ "$ok_line" -eq 1 ] || printf '%s:%s: %s\n' "$f" "$n" "$(printf '%s' "$text" | sed 's/^[[:space:]]*//' | cut -c1-120)"
done)
assert_eq "home#186: every signal in lib, bin, hooks and tests goes through a checked helper (ho_signal, ho_signal_group, ho_test_kill, ho_test_kill_group, ho_sweep_signal)" "" "$raw"
named=$(cd "$root" && grep -rnE "p$w|${w}all" lib bin hooks tests tools 2>/dev/null | grep -v '^tests/t_sessions_close.sh:.*p\[k\]ill' | grep -v '^tests/t_kill_guard.sh:' || true)
assert_eq "home#186 (H-103): no process is stopped by its name, anywhere" "" "$named"
assert_eq "home#186: the guard read the engine and the tests (not an empty tree)" yes \
  "$([ -f "$root/lib/common.sh" ] && [ -f "$root/tests/lib.sh" ] && [ -f "$root/tests/run.sh" ] && echo yes || echo no)"

# ---- 2. the helpers refuse every value that is not one PID above 1 ----
# fn_body <file> <name>: the source of one shell function of that file, to define it here.
fn_body() { awk -v n="$2" '$0 ~ ("^" n "\\(\\) *\\{") { on = 1 } on { print } on && /^\}/ { exit }' "$1"; }
bad_values=$(printf '%s\n' "" 0 1 00 01 -1 -5 " 7" "7 " 7x 1e3 +7 "9999999999" "1 2")
sent=$(
  # Inside this subshell only: a "$w" that prints instead of sending.
  eval "$w() { printf 'SENT %s\n' \"\$*\"; return 0; }"
  for fn in ho_pid_ok ho_signal ho_signal_group ho_group_is_own_child ho_group_stop; do eval "$(fn_body "$root/lib/common.sh" "$fn")"; done
  eval "$(fn_body "$root/lib/deliver.sh" ho_deliver_stop_group)"
  eval "$(fn_body "$root/tests/run.sh" ho_sweep_signal)"
  while IFS= read -r v; do
    ho_signal TERM "$v" || true
    ho_signal KILL "$v" || true
    ho_signal_group TERM "$v" || true
    ho_group_stop "$v" || true
    HO_DELIVER_GRACE=0 ho_deliver_stop_group "$v" || true
    ho_test_kill "$v" || true
    ho_test_kill -KILL "$v" || true
    ho_test_kill_group TERM "$v" || true
    ho_sweep_signal TERM "$v" "$HO_TEST_WORK" || true
  done <<EOF_VALUES
$bad_values
EOF_VALUES
  echo end
)
assert_eq "home#186: no helper sends anything for an empty value, 0, 1, a negative value or text" end "$sent"
one=$(
  eval "$w() { printf '%s\n' \"\$*\"; return 0; }"
  eval "$(fn_body "$root/lib/common.sh" ho_pid_ok)"; eval "$(fn_body "$root/lib/common.sh" ho_signal)"
  ho_signal TERM 0042
)
assert_eq "home#186: a valid PID is sent to that one process, as a plain number" "-s TERM 42" "$one"
assert_eq "home#186: a signal name that is not plain letters is refused" 1 \
  "$(eval "$(fn_body "$root/lib/common.sh" ho_pid_ok)"; eval "$(fn_body "$root/lib/common.sh" ho_signal)"; ho_signal '-1' 4242 && echo 0 || echo 1)"
own_group=$(ps -o pgid= -p "$$" 2>/dev/null | tr -d ' ')
assert_eq "home#186: the engine never signals its own process group" "" "$(
  eval "$w() { printf 'SENT %s\n' \"\$*\"; return 0; }"
  for fn in ho_pid_ok ho_signal_group; do eval "$(fn_body "$root/lib/common.sh" "$fn")"; done
  ho_signal_group TERM "$own_group" || true)"
assert_eq "home#186: the tests never signal their own process group" "" "$(
  eval "$w() { printf 'SENT %s\n' \"\$*\"; return 0; }"
  ho_test_kill_group TERM "$own_group")"

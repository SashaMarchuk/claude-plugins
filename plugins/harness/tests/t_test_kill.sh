# home#186: a test's cleanup signals only its own processes. A PID kept in a session record or a
# PID file can outlive its process; the system may then give the number to another process, such
# as a test of another suite running at the same time. Before, every cleanup sent SIGTERM to such
# a PID blindly, and a t_codex_limits run ended by SIGTERM in the middle of a check.
alive() { kill -0 "$1" 2>/dev/null; }
gone() { local i=0; while alive "$1" && [ "$i" -lt 50 ]; do sleep 0.1; i=$((i + 1)); done; ! alive "$1"; }
mkdir -p "$HO_TEST_WORK/proj/.harness/runs/r1/sessions"
(cd / && exec bash -c 'sleep 8; :' ho-foreign-process) & foreign=$!
bash -c 'sleep 8; :' "$HO_TEST_WORK/own-process" & own=$!
sid=11111111-2222-4333-8444-555555555555
bash -c 'sleep 8; :' "$sid" & sess=$!
printf '{"session_id": "%s", "pid": %s}\n' "$sid" "$sess" > "$HO_TEST_WORK/proj/.harness/runs/r1/sessions/s1.json"
(cd "$HO_TEST_WORK/proj" && exec bash -c 'sleep 8; :' ho-runtime-no-id) & incwd=$!
sleep 0.3
ho_test_kill "$foreign"
ho_test_kill "$own"
ho_test_kill "$sess"
ho_test_kill "$incwd"
assert_eq "a process whose command line names the test's folder is stopped" yes "$(gone "$own" && echo yes || echo no)"
assert_eq "a process that carries a session ID recorded in the test is stopped" yes "$(gone "$sess" && echo yes || echo no)"
assert_eq "a process that runs in a folder of the test is stopped" yes "$(gone "$incwd" && echo yes || echo no)"
sleep 0.5
assert_eq "a process of someone else under a recorded PID is left alone" yes "$(alive "$foreign" && echo yes || echo no)"
assert_eq "a value that is not a PID does nothing" 0 "$(ho_test_kill "x1"; echo $?)"
kill -TERM "$foreign" 2>/dev/null || true
wait "$foreign" "$own" "$sess" "$incwd" 2>/dev/null || true

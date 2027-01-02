: "${HO_TESTS_DIR:?start this file with tests/run.sh t_test_kill.sh}"
# home#186: a test's cleanup signals only its own processes. A PID kept in a session record or a
# PID file can outlive its process; the system may then give the number to another process, such
# as a test of another suite running at the same time. Before, every cleanup sent SIGTERM to such
# a PID blindly, and a t_codex_limits run ended by SIGTERM in the middle of a check.
alive() { kill -0 "$1" 2>/dev/null; }
gone() { local i=0; while alive "$1" && [ "$i" -lt 50 ]; do sleep 0.1; i=$((i + 1)); done; ! alive "$1"; }
mkdir -p "$HO_TEST_WORK/proj/.harness/runs/r1/sessions"
# Not a job of this test: its parent ends at once, so it is a stranger that took a recorded PID.
foreign=$( (cd / && exec bash -c 'sleep 8; :' ho-foreign-process) > /dev/null 2>&1 < /dev/null & echo $! )
# detached <cmd...>: start it with a parent that ends at once (not a job of this test); its PID.
detached() { ( "$@" > /dev/null 2>&1 < /dev/null & echo $! ); }
own=$(detached bash -c 'sleep 8; :' "$HO_TEST_WORK/own-process")
sid=11111111-2222-4333-8444-555555555555
sess=$(detached bash -c 'sleep 8; :' "$sid")
printf '{"session_id": "%s", "pid": %s}\n' "$sid" "$sess" > "$HO_TEST_WORK/proj/.harness/runs/r1/sessions/s1.json"
incwd=$(cd "$HO_TEST_WORK/proj" && detached bash -c 'sleep 8; :' ho-runtime-no-id)
(cd / && exec bash -c 'sleep 8; :' ho-own-job) & job=$!
sleep 0.3
ho_test_kill "$foreign"
ho_test_kill "$own"
ho_test_kill "$sess"
ho_test_kill "$incwd"
ho_test_kill -KILL "$job"
assert_eq "a process whose command line names the test's folder is stopped" yes "$(gone "$own" && echo yes || echo no)"
assert_eq "a process that carries a session ID recorded in the test is stopped" yes "$(gone "$sess" && echo yes || echo no)"
assert_eq "a process that runs in a folder of the test is stopped" yes "$(gone "$incwd" && echo yes || echo no)"
assert_eq "a job of the test itself is stopped (here by -KILL)" yes "$(gone "$job" && echo yes || echo no)"
sleep 0.5
assert_eq "a process of someone else under a recorded PID is left alone" yes "$(alive "$foreign" && echo yes || echo no)"
assert_eq "a value that is not a PID does nothing" 0 "$(ho_test_kill "x1"; echo $?)"
# The stranger ends by itself (8 s); nothing here may signal it.
wait "$job" 2>/dev/null || true

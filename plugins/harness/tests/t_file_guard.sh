: "${HO_TESTS_DIR:?start this file with tests/run.sh t_file_guard.sh}"
# issue #286: a test file started without the runner ("bash tests/t_ship.sh") went on after its setup
# file failed to load. Its scratch paths were empty, so its git commands worked on the real
# repository. Every test file and setup file now stops at its first command without the runner.
first_command() { awk '!/^[[:space:]]*(#|$)/ { print; exit }' "$1"; }
bad_files="" n=0
for f in "$HO_TESTS_DIR"/t_*.sh "$HO_TESTS_DIR"/*-setup.sh; do
  n=$((n + 1))
  case $(first_command "$f") in ': "${HO_TESTS_DIR:?start this file with tests/run.sh '*'}"') ;; *) bad_files="$bad_files ${f##*/}" ;; esac
done
assert_eq "#286: the first command of each of the $n test and setup files is the guard" "" "$bad_files"

# What the guard does, shown with a file of its own: never by starting a real test file here.
{ first_command "$HO_TESTS_DIR/t_ship.sh"; printf 'echo went on\ntouch "%s/went-on"\n' "$PWD"; } > probe.sh
rc=0; out=$(env -u HO_TESTS_DIR bash probe.sh 2>&1) || rc=$?
assert_eq "#286: without the runner the file ends with an error" yes "$([ "$rc" -ne 0 ] && echo yes || echo no)"
assert_contains "#286: the error names the right command" "$out" "start this file with tests/run.sh t_ship.sh"
assert_eq "#286: nothing after the guard runs" no "$([ -e went-on ] && echo yes || echo no)"
assert_eq "#286: with the runner's variable the file goes on" "went on" "$(HO_TESTS_DIR=x bash probe.sh)"

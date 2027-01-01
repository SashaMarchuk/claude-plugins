: "${HO_TESTS_DIR:?start this file with tests/run.sh t_ship_away.sh}"
# Issue #287: "ship push" and "ship pr" when the git remote cannot be reached. Nothing was refused, so
# they exit 69 and the caller tries again; a push that git refuses is still 70.
. "$HO_TESTS_DIR/ship-setup.sh"
# A git that can lose the network: with $base/down every push and ls-remote fails; a line in
# $base/once ("push" or "ls-remote") fails the next call of that kind only.
real_git=$(command -v git)
mkdir -p "$base/bin"
cat > "$base/bin/git" <<SH
#!/bin/bash
for a in "\$@"; do
  case \$a in push | ls-remote)
    echo "\$a" >> "$base/net.log"
    if [ -e "$base/down" ]; then echo "fatal: unable to access the remote" >&2; exit 128; fi
    if [ "\$(cat "$base/once" 2>/dev/null)" = "\$a" ]; then rm -f "$base/once"; echo "fatal: unable to access the remote" >&2; exit 128; fi
    break ;;
  esac
done
exec "$real_git" "\$@"
SH
chmod +x "$base/bin/git"
export PATH="$base/bin:$PATH"
kinds() { jq -r --arg k "$1" 'select(.kind == $k) | .kind' "$run/ledger.jsonl" | wc -l | tr -d ' '; }

mkrun draft-pr
t=$(issue "fix the login")
b="harness/$t-fix-the-login"
: > "$base/down"
assert_eq "#287: a push with the remote away exits 69" 69 "$(ship_rc push "$lane" --ticket "$t" --title "Fix the login")"
assert_eq "#287: it is no failed push, and there is no ship record" "0 no" "$(kinds ship-push-failed) $([ -e "$run/ship/$lane.json" ] && echo yes || echo no)"
rm -f "$base/down"

# The network is back between the push and the look at the remote: not a refusal.
echo push > "$base/once"
assert_eq "#287: a push that failed once goes through when the remote answers" 0 "$(ship_rc push "$lane" --ticket "$t" --title "Fix the login")"
assert_eq "#287: the remote has the commit" "$sha" "$(remote_sha "$b")"

# The network goes away after the push, before the check of it.
rm -f "$run/ship/$lane.json"
echo ls-remote > "$base/once"
assert_eq "#287: a push that cannot be checked exits 69" 69 "$(ship_rc push "$lane" --ticket "$t" --title "Fix the login")"
assert_eq "#287: the next try confirms it" 0 "$(ship_rc push "$lane" --ticket "$t" --title "Fix the login")"

# The pull request.
pass_ok
: > "$base/down"
export HO_FAKE_GH_FAIL="pr create"
assert_eq "#287: a PR that cannot be opened with the remote away exits 69" 69 "$(ship_rc pr "$lane")"
assert_eq "#287: it is no failed PR" 0 "$(kinds ship-pr-failed)"
rm -f "$base/down"
assert_eq "home#460: a PR call that the API answers with HTTP 503 exits 69, although git works" "69 0" "$(ship_rc pr "$lane") $(kinds ship-pr-failed)"
unset HO_FAKE_GH_FAIL
# $base/create: "refuse" is GitHub's own no; "lost" opens the PR and loses the answer.
fake_gh=$(command -v gh)
cat > "$base/bin/gh" <<SH
#!/bin/bash
if [ "\${1-} \${2-}" = "pr create" ]; then case \$(cat "$base/create" 2>/dev/null) in
  refuse) echo "pull request create failed: HTTP 422: no commits between main and the branch" >&2; exit 1 ;;
  exists) echo "a pull request for branch already exists" >&2; exit 1 ;;
  lost) rm -f "$base/create"; "$fake_gh" "\$@" >/dev/null; echo "unexpected EOF" >&2; exit 1 ;;
esac; fi
exec "$fake_gh" "\$@"
SH
chmod +x "$base/bin/gh"
echo refuse > "$base/create"
assert_eq "#287: a PR that GitHub refuses still exits 70" 70 "$(ship_rc pr "$lane")"
echo exists > "$base/create"
assert_eq "home#460: a PR that exists but is not shown at this commit yet is a wait" 69 "$(ship_rc pr "$lane")"
echo lost > "$base/create"
assert_eq "home#460: a PR that opened although the answer was lost is taken" 0 "$(HO_FAKE_GH_REMOTE=$base/remote.git ship_rc pr "$lane")"
assert_eq "home#460: it is the one PR of the branch" "1 1" "$(jq -r .pr "$run/ship/$lane.json") $(find "$HO_FAKE_GH_DIR/prs" -name '*.json' | wc -l | tr -d ' ')"

# The text of the open PR after a new push. The push itself goes through.
cat > "$base/bin/gh" <<SH
#!/bin/bash
if [ "\${1-} \${2-}" = "pr edit" ] && [ -e "$base/edit-down" ]; then : > "$base/down"; exit 1; fi
exec "$fake_gh" "\$@"
SH
chmod +x "$base/bin/gh"
: > "$base/edit-down"
assert_eq "#287: a PR text that cannot be updated with the remote away exits 69" 69 "$(ship_rc push "$lane" --ticket "$t" --title "Fix the login")"
assert_eq "#287: the record says the text is still due" true "$(jq -r .body_due "$run/ship/$lane.json")"
rm -f "$base/edit-down" "$base/down"
assert_eq "#287: the next push updates it" "0 null" "$(ship_rc push "$lane" --ticket "$t" --title "Fix the login") $(jq -r .body_due "$run/ship/$lane.json")"

# A refusal: the remote answers and does not take the branch.
printf '#!/bin/sh\necho "branch rule: no" >&2\nexit 1\n' > "$base/remote.git/hooks/pre-receive"
chmod +x "$base/remote.git/hooks/pre-receive"
assert_eq "#287: a push that git refuses still exits 70" 70 "$(ship_rc push "$lane" --ticket "$t" --title "Other name")"
assert_eq "#287: and is recorded as failed once" 1 "$(kinds ship-push-failed)"

# home#460: a branch may be named after a time-out; its name in GitHub's own no is no lost connection.
away() { printf '%s\n' "$1" > "$base/gh.err"; ( . "$HO_PLUGIN_ROOT/lib/common.sh"; . "$HO_PLUGIN_ROOT/lib/ship.sh"; ho_ship_api_away "$base/gh.err" harness/12-fix-timeout && echo away || echo refused ); }
assert_eq "home#460: a refusal that names the branch stays a refusal" refused "$(away "No commits between main and harness/12-fix-timeout")"
assert_eq "home#460: a time-out is away" away "$(away "Post https://api.github.com/graphql: net/http: request timed out")"

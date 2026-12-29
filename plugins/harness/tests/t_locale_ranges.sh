: "${HO_TESTS_DIR:?start this file with tests/run.sh t_locale_ranges.sh}"
# Locales: C en_US.UTF-8
# claude-plugins#325: a character range in a pattern means its ASCII characters under every locale of the user. bash 3.2 of
# macOS orders a range by the locale: a letter was no printable character for [!\ -~], and "B" was in [a-z].
h="$HO_PLUGIN_ROOT/bin/harness"
real=$LANG
unset LC_ALL LC_COLLATE
# probe <file with the lib or nothing>: how a fresh shell reads the ranges, and a length.
probe='[ -z "$1" ] || . "$1"
r=""
for c in A Z a z B é É 5; do
  case $c in [a-z]) r="$r a-z:$c" ;; esac
  case $c in [A-Z]) r="$r A-Z:$c" ;; esac
done
case "View teammates: x" in *[!\ -~]*) r="$r printable:no" ;; *) r="$r printable:yes" ;; esac
case "é" in *[!\ -~]*) ;; *) r="$r é:printable" ;; esac
echo "$r"'
want=" A-Z:A A-Z:Z a-z:a a-z:z A-Z:B printable:yes"
old=$(bash -c "$probe" _ "" 2>&1)
case "$(uname) $BASH_VERSION $real" in
  "Darwin 3.2."*" en_US.UTF-8")
    assert_eq "#325: without the engine's setting the fault is real here (setup)" yes "$([ "$old" != "$want" ] && echo yes || echo no)" ;;
esac
for how in "LANG=$real" "LC_ALL=$real" "LANG=C LC_ALL=$real" "LANG=$real LC_COLLATE=$real" "LANG=C LC_COLLATE=$real" "LANG=$real LC_ALL=$real LC_COLLATE=$real LC_CTYPE=C"; do
  assert_eq "#325: ranges are ASCII in the engine with $how" "$want" "$(env $how bash -c "$probe" _ "$HO_PLUGIN_ROOT/lib/common.sh" 2>&1)"
done
# A length still counts characters, and a program the engine starts keeps the user's locale.
n=2; [ "$real" != C ] || n=3
assert_eq "#325: a length still counts as the user's locale does" "$n" "$(bash -c '. "$1"; x=Vé; echo "${#x}"' _ "$HO_PLUGIN_ROOT/lib/common.sh")"
# The value of each category that a program gets (LC_ALL, else its own, else LANG), the GNU ones too:
# before the engine's setting, and after it (twice).
cats() { env -u LANG "$@" bash -c '[ -z "$1" ] || { . "$1"; . "$1"; }; exec bash -c "$2"' _ "$lib" 'for c in COLLATE CTYPE MESSAGES MONETARY NUMERIC TIME ADDRESS IDENTIFICATION MEASUREMENT NAME PAPER TELEPHONE; do
  v=LC_$c; v=${LC_ALL:-${!v:-${LANG:-C}}}; printf "%s=%s " "$c" "$v"; done'; }
for how in "LANG=$real" "LANG=C LC_ALL=$real" "LANG=$real LC_COLLATE=C" "LANG=C LC_COLLATE=$real" "LC_COLLATE=$real" \
  "LANG=$real LC_COLLATE=C LC_CTYPE=C" "LANG=$real LC_ALL=C LC_COLLATE=$real" "LC_CTYPE=$real" "LANG=$real LC_COLLATE=C LC_TIME=C LC_PAPER=C" "LC_ALL=$real LC_PAPER=C"; do
  lib="" before=$(cats $how); lib="$HO_PLUGIN_ROOT/lib/common.sh"
  assert_eq "#325: a program that the engine starts keeps the user's locale with $how" "$before" "$(cats $how)"
done

# The rules of the engine that such a range guards, asked through the engine itself.
base=$(cd -P "$PWD" && pwd); mkdir -p "$base/proj" "$base/user"
export HO_PROJECT_DIR="$base/proj" HO_USER_DIR="$base/user"
for name in Basic basicB "b"$'\303\251'; do
  rc=0; out=$("$h" flow steps "$name" 2>&1) || rc=$?
  assert_contains "#325: a flow name with a character outside a-z is refused ($name)" "$out" "bad flow name"
done
# The functions a launcher copies, and the hook, run without common.sh, so they hold no range.
for fn in $(sed -n 's/^ *declare -f \([a-z_]*\)$/\1/p' "$HO_PLUGIN_ROOT/lib/sessions.sh"); do
  body=$(bash -c 'for f in common sessions liveness; do . "$1/lib/$f.sh"; done; declare -f "$2"' _ "$HO_PLUGIN_ROOT" "$fn")
  assert_eq "#325: $fn, which a launcher copies, has a body" yes "$([ -n "$body" ] && echo yes || echo no)"
  assert_eq "#325: $fn holds no character range" "" "$(printf '%s\n' "$body" | grep -E '\[[^]]*[A-Za-z0-9]-[A-Za-z0-9]' || true)"
done
assert_eq "#325: the hook's own patterns hold no character range" "" "$(grep -E "^ *(case|[^ ]*\)).*\[!?[^]]*[A-Za-z0-9]-[A-Za-z0-9]" "$HO_PLUGIN_ROOT/hooks/liveness-hook.sh" || true)"

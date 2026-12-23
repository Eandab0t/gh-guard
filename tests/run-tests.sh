#!/usr/bin/env bash
# Offline tests for gh-guard's output layer. No network, no gh calls.
# Run: bash tests/run-tests.sh

set -u

. "$(dirname "$0")/../gh-guard.sh"

p=0; f=0
okmsg()   { p=$((p+1)); printf 'ok   - %s\n' "$1"; }
failmsg() { f=$((f+1)); printf 'FAIL - %s\n' "$1"; }
assert_eq()       { if [ "$2" = "$3" ]; then okmsg "$1"; else failmsg "$1 (got: $2)"; fi; }
assert_match()    { if printf '%s' "$2" | grep -q "$3"; then okmsg "$1"; else failmsg "$1"; fi; }
assert_no_match() { if printf '%s' "$2" | grep -q "$3"; then failmsg "$1"; else okmsg "$1"; fi; }

# --- no-color formatting (captured output is never a tty -> plain text) --------
out=$(say "branch rules" "done")
assert_eq "success line format" "[+] branch rules : done" "$out"
out=$(say "dependabot" "would-enable")
assert_eq "warning line format" "[!] dependabot   : would-enable" "$out"
out=$(say "secret push" "manual (UI toggle)")
assert_eq "long state kept intact" "[!] secret push  : manual (UI toggle)" "$out"

# --- quiet mode -----------------------------------------------------------------
QUIET=1
out=$(say "branch rules" "done")
assert_eq "quiet hides success" "" "$out"
out=$(say "branch rules" "would-create")
assert_eq "quiet keeps warning" "[!] branch rules : would-create" "$out"
out=$(section "owner/repo")
assert_eq "quiet hides section" "" "$out"
QUIET=0
out=$(section "owner/repo")
assert_eq "section separates checks" $'\n== owner/repo ==' "$out"

# --- failure formatting (stderr) -------------------------------------------------
err=$(fail "gh CLI not found - https://cli.github.com" 2>&1)
assert_eq "failure line to stderr" "[x] gh CLI not found - https://cli.github.com" "$err"

# --- no ANSI escapes anywhere -----------------------------------------------------
assert_no_match "no color codes when captured" "$out$err" $'\033'

# --- missing gh: failure formatting + exit code ------------------------------------
here=$(cd "$(dirname "$0")" && pwd)
out=$(PATH=/usr/bin bash "$here/../gh-guard.sh" --repo "x/y" 2>&1); code=$?
assert_eq    "missing gh exits 1"     "1" "$code"
assert_match "missing gh prints [x]"  "$out" '\[x\] gh CLI not found'
assert_no_match "missing gh leaks no paths" "$out" "$here"

# --- --all when gh cannot read the logged-in user -----------------------------------
stub=$(mktemp -d)
printf '#!/usr/bin/env bash\nexit 1\n' >"$stub/gh"
chmod +x "$stub/gh"
out=$(PATH="$stub:$PATH" bash "$here/../gh-guard.sh" --all 2>&1); code=$?
assert_eq    "--all with failing gh exits 1"    "1" "$code"
assert_match "--all with failing gh says why"   "$out" '\[x\] could not read the logged-in GitHub user'
assert_no_match "--all prints no Done on failure" "$out" '^Done\.$'
rm -rf "$stub"

printf '\n'
if [ "$f" -gt 0 ]; then printf '%s test(s) failed\n' "$f"; exit 1; fi
printf 'all %s tests passed\n' "$p"

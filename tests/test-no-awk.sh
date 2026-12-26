#!/usr/bin/env bash
set -Eeo pipefail
IFS=$'\n\t'
ROOT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
UPSKILL="${UPSKILL:-$ROOT_DIR/upskill}"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
mkdir -p "$TMP/no-awk" "$TMP/awk" "$TMP/broken-awk" "$TMP/home"
for cmd in uname bash env cat chmod cp dirname basename find head sed mkdir mktemp rm grep wc tr mv ln ls date; do
  ln -s "$(command -v "$cmd")" "$TMP/no-awk/$cmd"
done
ln -s "$(command -v awk)" "$TMP/awk/awk"
cat > "$TMP/no-awk/curl" <<'CURL'
#!/usr/bin/env bash
while [[ $# -gt 0 ]]; do
  if [[ "$1" == -o ]]; then output="$2"; shift; fi
  shift
done
printf '[{"sha":"1111111111111111111111111111111111111111"}]' > "$output"
printf '200'
CURL
cat > "$TMP/broken-awk/awk" <<'AWK'
#!/usr/bin/env bash
if [[ "${!#}" == */.upskill ]]; then
  [[ "$AWK_FAILURE" != 137 ]] || kill -KILL $$
  exit "$AWK_FAILURE"
fi
exec "$REAL_AWK" "$@"
AWK
chmod +x "$TMP/no-awk/curl" "$TMP/broken-awk/awk"
REAL_AWK="$TMP/awk/awk"
export REAL_AWK
unset GITHUB_TOKEN GH_TOKEN SLICC_PAGE_LOOPBACK

skill() {
  mkdir -p "$1"
  printf -- '---\nname: %s\ndescription: fixture\n---\n' "${1##*/}" > "$1/SKILL.md"
}
marker() {
  printf '{"kind":"github","source":"test/repo","path":"skills/%s","sha":"1111111111111111111111111111111111111111",%s"files":["SKILL.md"]}\n' "${1##*/}" "$2" > "$1/.upskill"
}
fail() {
  echo "FAIL: $1"
  cat "$TMP/out" "$TMP/err"
  exit 1
}
run() {
  local path="$1" status=0
  shift
  (cd "$TMP" && HOME="$TMP/home" PATH="$path" "$UPSKILL" "$@") > "$TMP/out" 2> "$TMP/err" || status=$?
  RUN_STATUS=$status
}
succeeds() {
  local IFS=' '
  run "$TMP/awk:$TMP/no-awk" "$@"
  [[ "$RUN_STATUS" -eq 0 ]] || fail "$* exits with $RUN_STATUS"
}
stops() {
  local IFS=' '
  local path="$1" message="$2"
  shift 2
  run "$path" "$@"
  [[ "$RUN_STATUS" -eq 1 ]] || fail "$* exits with $RUN_STATUS instead of 1"
  grep -Fxq "Error: $message" "$TMP/err" || fail "$* does not say: $message"
  ! grep -q 'No installed skills' "$TMP/out" || fail "$* denies the marker"
}

skill "$TMP/valid/demo"
marker "$TMP/valid/demo" ''
mkdir -p "$TMP/plugins/tool"
marker "$TMP/plugins/tool" '"type":"plugin",'
skill "$TMP/invalid/broken"
printf '{"kind":"github",' > "$TMP/invalid/broken/.upskill"
skill "$TMP/invalid/unmarked"

if PATH="$TMP/no-awk" command -v awk >/dev/null; then echo 'FAIL: awk is not hidden'; exit 1; fi
missing='Required command not found: awk'
stops "$TMP/no-awk" "$missing" outdated --dest valid
stops "$TMP/no-awk" "$missing" list --dest valid
stops "$TMP/no-awk" "$missing" info demo --dest valid
stops "$TMP/no-awk" "$missing" update demo --dest valid
stops "$TMP/no-awk" "$missing" update --all --dest valid

for AWK_FAILURE in 126 127 137; do
  export AWK_FAILURE
  broken="$TMP/broken-awk:$TMP/no-awk"
  unreadable="Could not read valid/demo/.upskill: awk failed with status $AWK_FAILURE"
  stops "$broken" "$unreadable" outdated --dest valid
  stops "$broken" "$unreadable" list --dest valid
  stops "$broken" "$unreadable" info demo --dest valid
  stops "$broken" "$unreadable" update demo --dest valid
  stops "$broken" "$unreadable" update --all --dest valid
  stops "$broken" "Could not read plugins/tool/.upskill: awk failed with status $AWK_FAILURE" list --dest plugins
done

succeeds outdated --dest valid
grep -Fxq 'All 1 tracked skill(s) are up to date.' "$TMP/out" || fail 'outdated with awk'
succeeds list --dest valid
grep -q 'test/repo@1111111' "$TMP/out" || fail 'list with awk'
succeeds info demo --dest valid
grep -Fxq 'Installed from: github:test/repo' "$TMP/out" || fail 'info with awk'
succeeds update demo --dest valid
grep -Fxq 'demo is up to date (test/repo@1111111)' "$TMP/err" || fail 'update with awk'
succeeds list --dest plugins
grep -q 'test/repo@1111111' "$TMP/out" || fail 'list of plugins with awk'

for command in outdated 'update --all'; do
  IFS=' ' read -r -a args <<< "$command"
  succeeds "${args[@]}" --dest invalid
  grep -Fxq 'No installed skills with a .upskill marker found.' "$TMP/out" || fail "$command with an invalid marker"
  [[ ! -s "$TMP/err" ]] || fail "$command is not quiet about an invalid marker"
done
succeeds list --dest invalid
grep -Fxq 'Found 2 skill(s)' "$TMP/out" || fail 'list with an invalid marker'
[[ ! -s "$TMP/err" ]] || fail 'list is not quiet about an invalid marker'
succeeds info broken --dest invalid
grep -Fxq 'Installed from: unknown (no .upskill marker)' "$TMP/out" || fail 'info with an invalid marker'
[[ ! -s "$TMP/err" ]] || fail 'info is not quiet about an invalid marker'
skill "$TMP/invalid/demo"
marker "$TMP/invalid/demo" ''
succeeds outdated --dest invalid
grep -Fxq 'All 1 tracked skill(s) are up to date.' "$TMP/out" || fail 'outdated next to an invalid marker'
[[ ! -s "$TMP/err" ]] || fail 'outdated is not quiet next to an invalid marker'
echo 'NO-AWK TESTS PASSED'

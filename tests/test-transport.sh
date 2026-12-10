#!/usr/bin/env bash
set -Eeo pipefail
IFS=$'\n\t'
ROOT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
UPSKILL="${UPSKILL:-$ROOT_DIR/upskill}"
for cmd in git tar gzip jq; do
  if ! command -v "$cmd" >/dev/null 2>&1; then
    echo "SKIP: $cmd not installed"
    exit 0
  fi
done
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
FIX="$TMP/fixtures"
REPO="$FIX/repo.git"
mkdir -p "$TMP/bin" "$TMP/bin-jq" "$TMP/bin-tar" "$TMP/bin-drop" "$TMP/bin-unzip" "$TMP/bin-ghgit" "$FIX" "$TMP/home"

g() { git -C "$TMP/work" -c user.name=t -c user.email=t@example.test -c commit.gpgsign=false -c tag.gpgsign=false "$@"; }
skill_md() { printf -- '---\nname: %s\ndescription: %s\n---\n%s\n' "$1" "$2" "$3"; }
mkdir -p "$TMP/work"
g init -q -b main
mkdir -p "$TMP/work/skills/demo/scripts" "$TMP/work/skills/folder-x" "$TMP/work/plugins/p1/skills/ps"
skill_md demo 'demo skill' 'demo v1' > "$TMP/work/skills/demo/SKILL.md"
printf '#!/usr/bin/env bash\necho demo\n' > "$TMP/work/skills/demo/scripts/run.sh"
chmod 755 "$TMP/work/skills/demo/scripts/run.sh"
ln -s scripts/run.sh "$TMP/work/skills/demo/link"
printf '\000\001\377' > "$TMP/work/skills/demo/data.bin"
printf 'hidden\n' > "$TMP/work/skills/demo/.hidden"
printf 'spaced\n' > "$TMP/work/skills/demo/with space.txt"
skill_md 'Other Name' 'folder and name differ' 'x' > "$TMP/work/skills/folder-x/SKILL.md"
printf '{\n  "name": "p1",\n  "version": "1.0.0"\n}\n' > "$TMP/work/plugins/p1/plugin.json"
skill_md ps 'plugin skill' 'ps' > "$TMP/work/plugins/p1/skills/ps/SKILL.md"
printf 'readme\n' > "$TMP/work/README.md"
g add -- README.md plugins skills
g commit -q -m one
C1=$(g rev-parse HEAD)
g tag v1
g checkout -q -b feature/x
skill_md demo 'demo skill' 'demo on feature/x' > "$TMP/work/skills/demo/SKILL.md"
g commit -q -am feature
C3=$(g rev-parse HEAD)
g checkout -q -b intl main
mkdir -p "$TMP/work/skills/café/scripts"
skill_md cafe 'non-ASCII folder' 'cafe' > "$TMP/work/skills/café/SKILL.md"
printf '#!/usr/bin/env bash\necho ü\n' > "$TMP/work/skills/café/scripts/ünï.sh"
chmod 755 "$TMP/work/skills/café/scripts/ünï.sh"
printf 'notes\n' > "$TMP/work/skills/café/notes.txt"
printf 'back\n' > "$TMP/work/skills/café/back\\slash [x]*.txt"
g add -- skills
g commit -q -m intl
g checkout -q main
printf 'readme 2\n' > "$TMP/work/README.md"
g commit -q -am two
C2=$(g rev-parse HEAD)
git clone -q --bare "$TMP/work" "$REPO"
advance_main() {
  skill_md demo 'demo skill' 'demo v4' > "$TMP/work/skills/demo/SKILL.md"
  printf 'new\n' > "$TMP/work/skills/demo/scripts/new.txt"
  g add -- skills
  g commit -q -m four
  git -C "$TMP/work" push -q "$REPO" main
  git -C "$TMP/work" rev-parse HEAD
}

cat > "$TMP/bin/curl" <<'CURL'
#!/usr/bin/env bash
set -e
PATH="$HOST_PATH"
config="" args=()
while [[ $# -gt 0 ]]; do
  case "$1" in
    -K) config="$2"; shift 2 ;;
    --parallel-max) shift 2 ;;
    *) args+=("$1"); shift ;;
  esac
done
for a in "${args[@]}"; do
  case "$a" in *Bearer*) printf 'token on the command line\n' >> "$FIXTURES/violations" ;; esac
done
if [[ -n "$config" ]]; then
  if grep -q Bearer "$config"; then printf 'token in -K config\n' >> "$FIXTURES/violations"; fi
  next_url=""
  while IFS= read -r line; do
    value="${line#* = \"}"; value="${value%\"}"; value="${value//\\\"/\"}"; value="${value//\\\\/\\}"
    case "$line" in
      "url = "*) next_url="$value" ;;
      "output = "*) printf '%s %s\n' "$("$0" "${args[@]}" -o "$value" "$next_url")" "$value" ;;
    esac
  done < "$config"
  exit 0
fi
set -- "${args[@]}"
output="/dev/stdout" url="" write_status="" auth=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    -o) output="$2"; shift 2 ;;
    -H)
      case "$2" in
        @*)
          f="${2#@}"
          printf '%s\n' "$f" >> "$FIXTURES/authfiles"
          mode=$(stat -c %a "$f" 2>/dev/null || stat -f %Lp "$f")
          [[ "$mode" == 600 ]] || printf 'auth file mode %s\n' "$mode" >> "$FIXTURES/violations"
          auth=$(sed -n 's/^Authorization: Bearer //p' "$f") ;;
        Authorization:*) auth="${2#Authorization: Bearer }" ;;
      esac
      shift 2 ;;
    -w) write_status=1; shift 2 ;;
    -*) shift ;;
    *) url="$1"; shift ;;
  esac
done
host="${url#https://}"; host="${host%%/*}"
case "$host" in
  api.github.com | codeload.github.com | raw.githubusercontent.com | github.com) ;;
  *) [[ -z "$auth" ]] || printf 'token sent to %s\n' "$host" >> "$FIXTURES/violations" ;;
esac
printf '%s\t%s\t%s\n' "$host" "${auth:+auth}" "$url" >> "$FIXTURES/requests"
R="$FIXTURES/repo.git"
status=200
reply() { status="$1"; printf '%s' "$2" > "$output"; }
decode() { printf '%b' "$(printf '%s' "$1" | sed 's/%\([0-9A-Fa-f][0-9A-Fa-f]\)/\\x\1/g')"; }
commit_of() { git -C "$R" rev-parse --verify -q "$1^{commit}" 2>/dev/null; }
denied=""
if [[ -n "$auth" && "$auth" != good ]]; then denied=bad; fi
if [[ -n "${PRIVATE:-}" && "$auth" != good ]]; then denied=${denied:-private}; fi
if [[ "$host" == raw.githubusercontent.com && -n "$auth" && -n "${RAW_REFUSES_TOKEN:-}" ]]; then denied=raw; fi
case "$url" in
  https://api.github.com/repos/test/missing* | https://codeload.github.com/test/missing/* | https://raw.githubusercontent.com/test/missing/*)
    reply 404 '{"message":"Not Found"}' ;;
  https://api.github.com/*)
    if [[ "$denied" == bad ]]; then reply 401 '{"message":"Bad credentials"}'
    elif [[ -n "$denied" ]]; then reply 404 '{"message":"Not Found"}'
    else
      rest="${url#https://api.github.com/repos/test/repo}"
      case "$rest" in
        "") reply 200 '{"default_branch":"main"}' ;;
        /commits\?*)
          ref=$(decode "$(printf '%s' "$rest" | sed -n 's/.*[?&]sha=\([^&]*\).*/\1/p')")
          path=$(decode "$(printf '%s' "$rest" | sed -n 's/.*[?&]path=\([^&]*\).*/\1/p')")
          sha=$(git -C "$R" log -1 --format=%H "${ref:-HEAD}" -- "$path" 2>/dev/null || true)
          if [[ -n "$sha" ]]; then reply 200 "[{\"sha\":\"$sha\"}]"; else reply 422 '{"message":"No commit found"}'; fi ;;
        /commits/*)
          ref=$(decode "${rest#/commits/}")
          if sha=$(commit_of "$ref"); then reply 200 "{\"sha\":\"$sha\"}"; else reply 422 '{"message":"No commit found for SHA"}'; fi ;;
        /git/trees/*)
          sha="${rest#/git/trees/}"; sha="${sha%%\?*}"
          git -C "$R" ls-tree -r -t -z --full-tree "$sha" | tr '\0' '\n' | awk -F '\t' '{ split($1, m, " "); printf "%s\t%s\t%s\t%s\n", m[1], m[2], m[3], $2 }' |
            jq -R -s --arg sha "$sha" '{sha: $sha, truncated: false, tree: [split("\n")[] | select(length > 0) | split("\t") | {mode: .[0], type: .[1], sha: .[2], path: .[3]}]}' > "$output" ;;
        /contents/*)
          path="${rest#/contents/}"; ref="${path##*\?ref=}"; path=$(decode "${path%%\?*}")
          git -C "$R" show "$ref:$path" > "$output" ;;
        /git/blobs/*)
          git -C "$R" cat-file blob "${rest#/git/blobs/}" > "$output" ;;
        *) reply 404 '{"message":"unexpected URL"}' ;;
      esac
    fi ;;
  https://raw.githubusercontent.com/test/repo/*)
    if [[ -n "$denied" ]]; then reply 404 '404: Not Found'
    else
      rest="${url#https://raw.githubusercontent.com/test/repo/}"; sha="${rest%%/*}"; path=$(decode "${rest#*/}")
      if [[ -n "${RAW_DOWN:-}" ]]; then reply 503 'unavailable'
      else git -C "$R" show "$sha:$path" > "$output" || reply 404 '404: Not Found'; fi
    fi ;;
  https://codeload.github.com/test/repo/*)
    rest="${url#https://codeload.github.com/test/repo/}"; kind="${rest%%/*}"; ref=$(decode "${rest#*/}")
    if [[ -n "${CODELOAD:-}" ]]; then
      [[ "$CODELOAD" != 000 ]] || { printf '000'; exit 7; }
      reply "$CODELOAD" 'blocked'
    elif [[ -n "$denied" ]]; then reply 404 'Not Found'
    elif [[ -n "${ARCHIVE:-}" ]]; then cat "$ARCHIVE" > "$output"
    else
      case "$ref" in
        refs/heads/*) sha=$(git -C "$R" rev-parse --verify -q "refs/heads/${ref#refs/heads/}^{commit}" || true) ;;
        refs/tags/*) sha=$(git -C "$R" rev-parse --verify -q "refs/tags/${ref#refs/tags/}^{commit}" || true) ;;
        *) sha=$(commit_of "$ref" || true) ;;
      esac
      if [[ -z "$sha" ]]; then reply 404 'Not Found'
      elif [[ "$kind" == tar.gz ]]; then git -C "$R" archive --format=tar.gz --prefix="repo-${sha:0:7}/" "$sha" > "$output"
      else git -C "$R" archive --format=zip --prefix="repo-${sha:0:7}/" "$sha" > "$output"; fi
    fi ;;
  *) reply 404 '{"message":"unexpected URL"}' ;;
esac
if [[ -n "$write_status" ]]; then printf '%s' "$status"; fi
CURL
cat > "$TMP/bin-ghgit/gh" <<'GH'
#!/usr/bin/env bash
[[ "$*" != "auth token" ]] || exit 1
printf 'gh %s\n' "$*" >> "$FIXTURES/violations"
exit 1
GH
cat > "$TMP/bin-ghgit/git" <<'GIT'
#!/usr/bin/env bash
printf 'git %s\n' "$*" >> "$FIXTURES/violations"
exit 1
GIT
for cmd in uname bash cat chmod cp dirname basename find head tail awk sed mkdir mktemp rm rmdir grep wc tr mv ln cmp readlink date sort cut env ls stat; do
  ln -s "$(command -v "$cmd")" "$TMP/bin/$cmd"
done
ln -s "$(command -v jq)" "$TMP/bin-jq/jq"
ln -s "$(command -v tar)" "$TMP/bin-tar/tar"
ln -s "$(command -v gzip)" "$TMP/bin-tar/gzip"
UTF8_LOCALE=$(locale -a 2>/dev/null | grep -i -E '^(C|en_US)\.utf-?8$' | head -n 1 || true)
HAVE_UNZIP=""
if command -v unzip >/dev/null 2>&1; then
  ln -s "$(command -v unzip)" "$TMP/bin-unzip/unzip"
  HAVE_UNZIP=1
fi
cat > "$TMP/bin-drop/tar" <<'TAR'
#!/usr/bin/env bash
PATH="$HOST_PATH"
args=() list=""
while [[ $# -gt 0 ]]; do
  if [[ "$1" == -T ]]; then list="$2"; shift 2; else args+=("$1"); shift; fi
done
if [[ -n "$list" ]]; then
  grep -v notes.txt "$list" > "$list.drop" || true
  exec tar "${args[@]}" -T "$list.drop"
fi
exec tar "${args[@]}"
TAR
ln -s "$(command -v gzip)" "$TMP/bin-drop/gzip"
chmod +x "$TMP/bin/curl" "$TMP/bin-ghgit/gh" "$TMP/bin-ghgit/git" "$TMP/bin-drop/tar"

export HOST_PATH="$PATH" FIXTURES="$FIX" HOME="$TMP/home"
unset GITHUB_TOKEN GH_TOKEN PNPM_HOME SLICC_PAGE_LOOPBACK PRIVATE RAW_REFUSES_TOKEN RAW_DOWN CODELOAD ARCHIVE
REST_PATH="$TMP/bin:$TMP/bin-jq"
TAR_PATH="$TMP/bin:$TMP/bin-jq:$TMP/bin-tar:$TMP/bin-ghgit"
TAR_ONLY_PATH="$TMP/bin:$TMP/bin-tar"
DROP_PATH="$TMP/bin:$TMP/bin-jq:$TMP/bin-drop"
ZIP_PATH="$TMP/bin:$TMP/bin-jq:$TMP/bin-unzip:$TMP/bin-ghgit"
ALL_PATH="$TMP/bin:$TMP/bin-jq:$TMP/bin-tar:$TMP/bin-unzip:$TMP/bin-ghgit"
JQ="$(command -v jq)"

FAILED=() PASSED=0 SKIPPED=0
fail() { printf '    FAIL: %s\n' "$*" >&2; return 1; }
up() { local p="$1"; shift; PATH="$p" "$UPSKILL" "$@"; }
count() { awk -F '\t' -v h="$1" -v p="${2:-}" '$1 == h && (p == "" || index($3, p)) { n++ } END { print n + 0 }' "$FIX/requests"; }
expect_count() {
  local got
  got=$(count "$1" "${3:-}")
  [[ "$got" -eq "$2" ]] || fail "expected $2 request(s) to $1${3:+ matching $3}, got $got: $(cut -f1,3 "$FIX/requests" | tr '\n' ' ')"
}
mj() { "$JQ" -r "$1" "$2/.upskill"; }
has() { grep -Fq -- "$2" "$1" || fail "$1 lacks: $2 ($(tr '\n' ' ' < "$1"))"; }
lacks() { if grep -Fq -- "$2" "$1"; then fail "$1 has: $2"; fi; }
no_violations() { if [[ -s "$FIX/violations" ]]; then fail "violations: $(tr '\n' ';' < "$FIX/violations")"; fi; }
auth_files_gone() {
  local f
  [[ -f "$FIX/authfiles" ]] || return 0
  while IFS= read -r f; do [[ ! -e "$f" ]] || fail "token file $f left behind"; done < "$FIX/authfiles"
}
demo_ok() {
  test -f "$1/SKILL.md" || fail "$1/SKILL.md missing"
  test -x "$1/scripts/run.sh" || fail "run.sh not executable"
  test ! -x "$1/SKILL.md" || fail "SKILL.md executable"
  test -L "$1/link" || fail "link is not a symlink"
  [[ "$(readlink "$1/link")" == scripts/run.sh ]] || fail "link target $(readlink "$1/link")"
  printf '\000\001\377' | cmp - "$1/data.bin" || fail "data.bin differs"
  test -f "$1/.hidden" || fail ".hidden missing"
  test -f "$1/with space.txt" || fail "file with a space missing"
}
marker_view() { "$JQ" -S 'del(.installed)' "$1/.upskill"; }
same_install() {
  diff -r "$1" "$2" -x .upskill || fail "$2 differs from $1"
  [[ "$(marker_view "$1")" == "$(marker_view "$2")" ]] || fail "markers differ: $(marker_view "$1") vs $(marker_view "$2")"
}
check() {
  local name="$1"
  shift
  printf 'Test: %s ... ' "$name"
  : > "$FIX/requests"
  rm -f "$FIX/violations" "$FIX/authfiles"
  local dir="$TMP/case-$((PASSED + ${#FAILED[@]} + SKIPPED))" rc
  mkdir -p "$dir"
  set +e
  (cd "$dir" && set -e && "$@") > "$dir.log" 2>&1
  rc=$?
  set -e
  if [[ $rc -eq 3 ]]; then
    SKIPPED=$((SKIPPED + 1))
    echo skipped
  elif [[ $rc -eq 0 ]] && ! grep -q '    FAIL:' "$dir.log"; then
    PASSED=$((PASSED + 1))
    echo ok
  else
    FAILED+=("$name")
    echo FAILED
    sed 's/^/    /' "$dir.log"
  fi
}
need_unzip() { [[ -n "$HAVE_UNZIP" ]] || exit 3; }

t_rest_list() {
  up "$REST_PATH" test/repo --list > list.log
  has list.log 'demo'
  has list.log 'Other Name'
  expect_count api.github.com 2
  expect_count api.github.com 1 /commits/HEAD
  expect_count api.github.com 1 /git/trees/
  expect_count raw.githubusercontent.com 4
  no_violations
}

t_rest_skill() {
  up "$REST_PATH" test/repo --skill demo --dest D
  demo_ok D/demo
  [[ "$(mj .sha D/demo)" == "$C2" ]] || fail "sha $(mj .sha D/demo)"
  [[ "$(mj '.ref // "none"' D/demo)" == none ]] || fail "ref recorded"
  expect_count api.github.com 2
  expect_count api.github.com 0 /contents/
  expect_count api.github.com 0 /git/blobs/
  no_violations
}

t_tar_list() {
  up "$TAR_PATH" test/repo --list > list.log
  has list.log 'demo'
  has list.log 'Other Name'
  has list.log 'p1'
  expect_count api.github.com 0
  expect_count raw.githubusercontent.com 0
  expect_count codeload.github.com 1 /tar.gz/HEAD
  no_violations
}

t_tar_skill_same_as_rest() {
  up "$TAR_PATH" test/repo --skill demo --skill 'Other Name' --dest T
  up "$REST_PATH" test/repo --skill demo --skill 'Other Name' --dest R
  demo_ok T/demo
  [[ "$(mj .sha T/demo)" == "$C2" ]] || fail "tarball sha $(mj .sha T/demo)"
  same_install R/demo T/demo
  same_install R/folder-x T/folder-x
  expect_count codeload.github.com 1
  expect_count api.github.com 2
  test ! -e "$TMP/home/.agents/plugins" || fail "plugin installed"
  no_violations
}

t_tar_all_and_plugin() {
  up "$TAR_PATH" test/repo --all --dest T > t.log 2>&1
  up "$REST_PATH" test/repo --all --dest R > r.log 2>&1
  for d in demo folder-x p1; do same_install "R/$d" "T/$d"; done
  test -f T/p1/plugin.json || fail "plugin not installed whole"
  [[ "$(mj .type T/p1)" == plugin ]] || fail "plugin marker type"
  expect_count codeload.github.com 1
  no_violations
}

t_zip_skill() {
  need_unzip
  up "$ZIP_PATH" test/repo --skill demo --dest Z
  up "$REST_PATH" test/repo --skill demo --dest R
  demo_ok Z/demo
  same_install R/demo Z/demo
  expect_count codeload.github.com 1 /zip/HEAD
  expect_count api.github.com 2
  no_violations
}

t_tar_only_without_jq() {
  up "$TAR_ONLY_PATH" test/repo --skill demo --dest T
  demo_ok T/demo
  [[ "$(mj .sha T/demo)" == "$C2" ]] || fail "sha"
  expect_count api.github.com 0
}

t_refs() {
  up "$TAR_PATH" test/repo -b feature/x --skill demo --dest B
  [[ "$(mj .ref B/demo)" == feature/x ]] || fail "ref $(mj .ref B/demo)"
  [[ "$(mj .sha B/demo)" == "$C3" ]] || fail "branch sha"
  has B/demo/SKILL.md 'demo on feature/x'
  expect_count codeload.github.com 1 /tar.gz/refs/heads/feature/x
  up "$TAR_PATH" test/repo@v1 --skill demo --dest V
  [[ "$(mj .ref V/demo)" == v1 && "$(mj .sha V/demo)" == "$C1" ]] || fail "tag"
  expect_count codeload.github.com 1 /tar.gz/refs/tags/v1
  up "$TAR_PATH" test/repo -b "$C1" --skill demo --dest S
  [[ "$(mj .sha S/demo)" == "$C1" ]] || fail "sha ref"
  up "$TAR_PATH" test/repo -b "${C3:0:7}" --skill demo --dest H
  [[ "$(mj .sha H/demo)" == "$C3" && "$(mj .ref H/demo)" == "${C3:0:7}" ]] || fail "short sha"
  up "$TAR_PATH" test/repo --path skills/demo --all --dest P
  demo_ok P/demo
  [[ "$(mj .path P/demo)" == skills/demo ]] || fail "path"
  if up "$TAR_PATH" test/repo --path skills/nope --all --dest N > nope.log 2>&1; then fail "missing --path succeeded"; fi
  has nope.log 'Path not found in repository: skills/nope'
  up "$REST_PATH" test/repo -b feature/x --skill demo --dest RB
  same_install RB/demo B/demo
  expect_count api.github.com 1 /commits/feature%2Fx
  expect_count api.github.com 2
}

t_fallthrough() {
  local code
  for code in 502 000; do
    rm -rf "D$code"
    : > "$FIX/requests"
    CODELOAD=$code up "$ALL_PATH" test/repo --skill demo --dest "D$code" > "$code.log" 2>&1
    demo_ok "D$code/demo"
    lacks "$code.log" "Error"
    lacks "$code.log" "HTTP $code"
    lacks "$code.log" "Warning"
    if [[ -n "$HAVE_UNZIP" ]]; then expect_count codeload.github.com 2; else expect_count codeload.github.com 1; fi
    expect_count api.github.com 2
  done
  : > "$FIX/requests"
  CODELOAD=503 up "$TAR_PATH" test/repo --skill demo --dest D503 > 503.log 2>&1
  demo_ok D503/demo
  has 503.log 'HTTP 503'
  no_violations
}

t_not_found_reported() {
  if up "$TAR_PATH" test/missing --list > a.log 2>&1; then fail "missing repository succeeded"; fi
  has a.log 'HTTP 404'
  has a.log 'Repository not found'
  if up "$TAR_ONLY_PATH" test/missing --list > b.log 2>&1; then fail "missing repository succeeded without jq"; fi
  has b.log 'Repository not found: test/missing'
  if up "$TAR_PATH" test/repo -b no-such-ref --list > c.log 2>&1; then fail "missing ref succeeded"; fi
  has c.log 'No commit found'
  no_violations
}

t_bad_token() {
  GITHUB_TOKEN=bad up "$TAR_PATH" test/repo --skill demo --dest T 2> t.err
  demo_ok T/demo
  has t.err 'GitHub rejected the token from GITHUB_TOKEN'
  [[ "$(grep -c 'rejected the token' t.err)" -eq 1 ]] || fail "warned more than once"
  : > "$FIX/requests"
  GH_TOKEN=bad up "$REST_PATH" test/repo --skill demo --dest R 2> r.err
  demo_ok R/demo
  has r.err 'GitHub rejected the token from GH_TOKEN (HTTP 401)'
  [[ "$(awk -F '\t' '$2 == "auth"' "$FIX/requests" | wc -l | tr -d ' ')" -eq 1 ]] || fail "token sent after it was rejected"
  expect_count api.github.com 3
  same_install R/demo T/demo
  : > "$FIX/requests"
  GITHUB_TOKEN=bad up "$REST_PATH" outdated --dest R > o.log 2> o.err
  [[ "$(grep -c 'rejected the token' o.err)" -eq 1 ]] || fail "outdated warned $(grep -c 'rejected the token' o.err) times"
  auth_files_gone
  no_violations
}

t_private_repo() {
  PRIVATE=1 GITHUB_TOKEN=good up "$TAR_PATH" test/repo --skill demo --dest T
  demo_ok T/demo
  expect_count codeload.github.com 1
  : > "$FIX/requests"
  PRIVATE=1 GITHUB_TOKEN=good up "$REST_PATH" test/repo --skill demo --dest R
  same_install R/demo T/demo
  expect_count api.github.com 2
  expect_count raw.githubusercontent.com 8
  : > "$FIX/requests"
  PRIVATE=1 RAW_REFUSES_TOKEN=1 GITHUB_TOKEN=good up "$REST_PATH" test/repo --skill demo --dest F > f.log 2>&1
  same_install R/demo F/demo
  has f.log 'raw.githubusercontent.com did not serve'
  expect_count api.github.com 1 /git/blobs/
  [[ "$(count api.github.com /contents/)" -eq 7 ]] || fail "contents fallback $(count api.github.com /contents/)"
  if PRIVATE=1 up "$TAR_PATH" test/repo --list > anon.log 2>&1; then fail "private repository readable anonymously"; fi
  has anon.log 'Repository not found'
  [[ "$(awk -F '\t' '$2 == "auth"' "$FIX/requests" | wc -l | tr -d ' ')" -gt 0 ]] || fail "no authenticated requests"
  auth_files_gone
  no_violations
}

t_raw_outage_falls_back_to_api() {
  RAW_DOWN=1 up "$REST_PATH" test/repo --skill demo --dest R > r.log 2>&1
  demo_ok R/demo
  expect_count raw.githubusercontent.com 8
  expect_count api.github.com 7 /contents/
  expect_count api.github.com 1 /git/blobs/
  no_violations
}

t_update_outdated_tar() {
  up "$TAR_PATH" test/repo --skill demo --skill 'Other Name' --dest D
  up "$TAR_PATH" outdated --dest D > before.log
  has before.log 'up to date'
  local c4
  c4=$(advance_main)
  up "$TAR_PATH" outdated --dest D > after.log
  has after.log 'demo'
  : > "$FIX/requests"
  up "$TAR_PATH" update --all --dest D
  [[ "$(mj .sha D/demo)" == "$c4" ]] || fail "update sha"
  has D/demo/SKILL.md 'demo v4'
  test -f D/demo/scripts/new.txt || fail "new file missing"
  [[ "$(mj '.files | index("scripts/new.txt") != null' D/demo)" == true ]] || fail "marker files"
  expect_count codeload.github.com 1
  git -C "$REPO" update-ref refs/heads/main "$C2"
}

same_files() {
  local rel n1 n2
  n1=$(find "$1" \( -type f -o -type l \) | wc -l | tr -d ' ')
  n2=$(find "$2" \( -type f -o -type l \) | wc -l | tr -d ' ')
  [[ "$n1" -eq "$n2" ]] || fail "$2 has $n2 files, $1 has $n1"
  while IFS= read -r rel; do
    [[ "$rel" == ./.upskill ]] && continue
    cmp "$1/$rel" "$2/$rel" || fail "$2/$rel differs from $1/$rel"
    [[ "$(test -x "$1/$rel" && echo x)" == "$(test -x "$2/$rel" && echo x)" ]] || fail "$rel mode differs"
  done < <(cd "$1" && find . -type f)
  [[ "$(marker_view "$1")" == "$(marker_view "$2")" ]] || fail "markers differ: $(marker_view "$1") vs $(marker_view "$2")"
}

intl_ok() {
  test -f "$1/café/SKILL.md" || fail "$1/café/SKILL.md missing"
  test -x "$1/café/scripts/ünï.sh" || fail "$1/café/scripts/ünï.sh missing or not executable"
  test -f "$1/café/notes.txt" || fail "$1/café/notes.txt missing"
  test -f "$1/café/back\\slash [x]*.txt" || fail "$1/café file with a backslash missing"
}

t_non_ascii_names() {
  local loc
  for loc in C "${UTF8_LOCALE:-}"; do
    [[ -n "$loc" ]] || continue
    rm -rf "T-$loc" "R-$loc" "Z-$loc"
    LC_ALL=$loc up "$TAR_PATH" test/repo -b intl --skill cafe --dest "T-$loc" > "t-$loc.log" 2>&1 || fail "tarball install under LC_ALL=$loc failed: $(cat "t-$loc.log")"
    LC_ALL=$loc up "$REST_PATH" test/repo -b intl --skill cafe --dest "R-$loc" > "r-$loc.log" 2>&1 || fail "REST install under LC_ALL=$loc failed: $(cat "r-$loc.log")"
    intl_ok "T-$loc"
    intl_ok "R-$loc"
    same_files "R-$loc/café" "T-$loc/café"
    LC_ALL=$loc up "$TAR_PATH" test/repo -b intl --path 'skills/café' --all --dest "P-$loc" > "p-$loc.log" 2>&1 || fail "--path with a non-ASCII folder under LC_ALL=$loc failed"
    intl_ok "P-$loc"
    if [[ -n "$HAVE_UNZIP" ]]; then
      : > "$FIX/requests"
      LC_ALL=$loc up "$ZIP_PATH" test/repo -b intl --skill cafe --dest "Z-$loc" > "z-$loc.log" 2>&1 || fail "ZIP-rung install under LC_ALL=$loc failed: $(cat "z-$loc.log")"
      intl_ok "Z-$loc"
      same_files "R-$loc/café" "Z-$loc/café"
    fi
  done
  no_violations
}

t_unresolvable_name_fails() {
  up "$DROP_PATH" test/repo -b intl --skill cafe --dest D > d.log 2>&1 && fail "an install missing a file succeeded"
  has d.log 'Could not extract skills/café/notes.txt'
  test ! -e D/café || fail "a partial skill was installed"
}

craft() {
  python3 - "$@" <<'PY'
import io, sys, tarfile, time, zipfile
kind, out = sys.argv[1], sys.argv[2]
def add(t, name, data=b"", link=None):
    i = tarfile.TarInfo(name)
    i.mtime = int(time.time())
    if link is not None:
        i.type = tarfile.SYMTYPE
        i.linkname = link
        t.addfile(i)
    elif name.endswith("/"):
        i.type = tarfile.DIRTYPE
        i.mode = 0o755
        t.addfile(i)
    else:
        i.size = len(data)
        i.mode = 0o644
        t.addfile(i, io.BytesIO(data))
skill = b"---\nname: demo\ndescription: d\n---\nx\n"
if kind == "zip":
    with zipfile.ZipFile(out, "w") as z:
        z.writestr("r/", b"")
        z.writestr("r/skills/demo/SKILL.md", skill)
        i = zipfile.ZipInfo("r/skills/demo/link")
        i.external_attr = (0o120777 << 16)
        z.writestr(i, sys.argv[3])
    sys.exit(0)
with tarfile.open(out, "w:gz", format=tarfile.PAX_FORMAT) as t:
    add(t, "r/")
    add(t, "r/skills/demo/SKILL.md", skill)
    if kind == "dotdot":
        add(t, "r/../evil", b"evil")
    elif kind == "link":
        add(t, "r/skills/demo/link", link=sys.argv[3])
    elif kind == "through":
        add(t, "r/skills/demo/d", link=sys.argv[3])
        add(t, "r/skills/demo/d/f", b"through")
    elif kind == "dup":
        add(t, "r/skills/demo/SKILL.md", skill)
    elif kind == "absolute":
        add(t, "/r/skills/demo/abs", b"abs")
PY
}

t_extraction_safety() {
  command -v python3 >/dev/null 2>&1 || exit 3
  mkdir -p outside
  local kind
  for kind in dotdot dup absolute; do
    craft "$kind" "$kind.tar.gz"
    if ARCHIVE="$PWD/$kind.tar.gz" up "$TAR_PATH" test/repo --all --dest "D-$kind" > "$kind.log" 2>&1; then fail "$kind archive accepted"; fi
    has "$kind.log" 'Unsafe path in GitHub archive'
  done
  craft through through.tar.gz "$PWD/outside"
  if ARCHIVE="$PWD/through.tar.gz" up "$TAR_PATH" test/repo --all --dest D-through > through.log 2>&1; then fail "write through a symlink accepted"; fi
  has through.log 'Unsafe path in GitHub archive'
  test ! -e outside/f || fail "wrote through a symlink"
  for kind in ../../../outside /etc/passwd ../x; do
    craft link link.tar.gz "$kind"
    if ARCHIVE="$PWD/link.tar.gz" up "$TAR_PATH" test/repo --all --dest D-link > link.log 2>&1; then fail "symlink to $kind accepted"; fi
    has link.log 'Unsafe symbolic link in repository: skills/demo/link'
    test ! -e D-link/demo || fail "skill with symlink to $kind installed"
  done
  test ! -e evil || fail "path traversal wrote evil"
  test ! -e "$TMP/evil" || fail "path traversal wrote evil"
  if [[ -n "$HAVE_UNZIP" ]]; then
    craft zip link.zip ../../outside
    if ARCHIVE="$PWD/link.zip" up "$ZIP_PATH" test/repo --all --dest Z-link > zip.log 2>&1; then fail "ZIP with an escaping symlink accepted"; fi
    has zip.log 'Unsafe symbolic link in repository: skills/demo/link'
  fi
  [[ -z "$(ls outside)" ]] || fail "outside written"
}

check "REST --list: two API requests, contents from raw" t_rest_list
check "REST --skill: two API requests, no per-file API calls" t_rest_skill
check "tarball --list: no API request, one codeload request" t_tar_list
check "tarball install equals the REST install" t_tar_skill_same_as_rest
check "tarball --all with a plugin, one extraction" t_tar_all_and_plugin
check "ZIP without gh, git or tar: no API request" t_zip_skill
check "tarball without jq" t_tar_only_without_jq
check "refs with slashes, tags, shas and --path" t_refs
check "unreachable codeload falls through silently" t_fallthrough
check "a missing repository or ref is reported" t_not_found_reported
check "a rejected token is reported and dropped" t_bad_token
check "private repository with a token" t_private_repo
check "raw outage falls back to the API" t_raw_outage_falls_back_to_api
check "update and outdated on tarball installs" t_update_outdated_tar
check "extraction safety" t_extraction_safety
check "non-ASCII and backslash names in every rung and locale" t_non_ascii_names
check "a member tar does not extract fails the install" t_unresolvable_name_fails

echo ""
echo "$PASSED passed, ${#FAILED[@]} failed, $SKIPPED skipped"
if [[ ${#FAILED[@]} -gt 0 ]]; then
  printf '  failed: %s\n' "${FAILED[@]}"
  exit 1
fi
echo 'TRANSPORT TESTS PASSED'

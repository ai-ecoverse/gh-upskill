#!/usr/bin/env bash
set -Eeo pipefail
IFS=$'\n\t'
ROOT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
mkdir -p "$TMP/bin" "$TMP/fixtures" "$TMP/home"
for cmd in uname bash cat chmod cp dirname basename find head awk sed jq mkdir mktemp rm grep wc tr mv ln cmp readlink ls; do
  ln -s "$(command -v "$cmd")" "$TMP/bin/$cmd"
done
cat > "$TMP/fixtures/tree.json" <<'JSON'
{"sha":"commit-sha","truncated":false,"tree":[{"path":"skills","type":"tree"},{"path":"skills/demo","type":"tree"},{"path":"skills/demo/SKILL.md","type":"blob","mode":"100644"},{"path":"skills/demo/.hidden","type":"blob","mode":"100644"},{"path":"skills/demo/run.sh","type":"blob","mode":"100755"},{"path":"skills/demo/data.bin","type":"blob","mode":"100644"},{"path":"skills/demo/link","type":"blob","mode":"120000","sha":"link-sha"},{"path":"other","type":"tree"},{"path":"other/SKILL.md","type":"blob","mode":"100644"},{"path":"other/unused","type":"blob","mode":"100644"}]}
JSON
cat > "$TMP/fixtures/SKILL.md" <<'MD'
---
name: demo
description: portable fixture
---
Portable fixture
MD
cat > "$TMP/fixtures/curl" <<'CURL'
#!/usr/bin/env bash
set -e
config="" args=()
while [[ $# -gt 0 ]]; do
  case "$1" in
    -K) config="$2"; shift 2 ;;
    --parallel-max) shift 2 ;;
    *) args+=("$1"); shift ;;
  esac
done
if [[ -n "$config" ]]; then
  printf '%s\n' "${args[*]}" >> "$FIXTURES/batches"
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
output="/dev/stdout" url="" accept="" auth="" write_status=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    -o) output="$2"; shift 2 ;;
    -H)
      case "$2" in
        Accept:*) accept="$2" ;;
        Authorization:*) auth="$2" ;;
        @*) auth=$(cat "${2#@}") ;;
      esac
      shift 2 ;;
    -w) write_status=1; shift 2 ;;
    -*) shift ;;
    *) url="$1"; shift ;;
  esac
done
printf '%s\n' "$url" >> "$FIXTURES/requests"
if [[ -n "${EXPECT_AUTH:-}" && "$auth" != "Authorization: Bearer $EXPECT_AUTH" ]]; then exit 1; fi
status=200
case "${API_SCENARIO:-}:$url" in
  rate:*) printf '{"message":"API rate limit exceeded"}' > "$output"; status=403 ;;
  denied:*) printf '{"message":"Forbidden"}' > "$output"; status=403 ;;
  truncated:*/git/trees/*) printf '{"sha":"commit-sha","truncated":true,"tree":[]}' > "$output" ;;
  unsafe:*/git/trees/*) printf '{"sha":"commit-sha","truncated":false,"tree":[{"type":"tree","path":"../escape"}]}' > "$output" ;;
  *:*/ai-ecoverse/gh-upskill/main/install.sh) cat "$FIXTURES/install.sh" > "$output" ;;
  *:*/ai-ecoverse/gh-upskill/main/upskill) cat "$FIXTURES/upskill" > "$output" ;;
  *:*/ai-ecoverse/gh-upskill/main/gh-upskill) cat "$FIXTURES/gh-upskill" > "$output" ;;
  *:*codeload.github.com/test/repo/*) printf 'ZIP fixture' > "$output" ;;
  *:*/repos/test/repo) printf '{"default_branch":"feature/portable"}' > "$output" ;;
  *:*/commits/*) printf '{"sha":"commit-sha"}' > "$output" ;;
  *:*/git/trees/*) cat "$FIXTURES/tree.json" > "$output" ;;
  *:https://raw.githubusercontent.com/test/repo/commit-sha/other/SKILL.md) printf '%s\n' '---' 'name: other' '---' > "$output" ;;
  *:https://raw.githubusercontent.com/test/repo/commit-sha/*SKILL.md) cat "$FIXTURES/SKILL.md" > "$output" ;;
  *:https://raw.githubusercontent.com/ai-ecoverse/skills/commit-sha/skills/demo/SKILL.md) cat "$FIXTURES/SKILL.md" > "$output" ;;
  *:https://raw.githubusercontent.com/test/repo/commit-sha/*data.bin) printf '\000\001\377' > "$output" ;;
  *:https://raw.githubusercontent.com/test/repo/commit-sha/*run.sh) printf '#!/usr/bin/env bash\necho portable\n' > "$output" ;;
  *:https://raw.githubusercontent.com/test/repo/commit-sha/*.hidden) printf 'hidden\n' > "$output" ;;
  *:https://raw.githubusercontent.com/test/repo/commit-sha/skills/demo/link) printf 'run.sh' > "$output" ;;
  *) printf '{"message":"unexpected URL"}' > "$output"; status=404 ;;
esac
if [[ "$url" == https://raw.githubusercontent.com/test/* ]]; then
  [[ "$accept" == 'Accept: application/vnd.github.raw+json' ]] || exit 1
fi
if [[ -n "$write_status" ]]; then printf '%s' "$status"; fi
CURL
cp "$ROOT_DIR/install.sh" "$ROOT_DIR/upskill" "$ROOT_DIR/gh-upskill" "$TMP/fixtures/"
cp "$TMP/fixtures/curl" "$TMP/bin/curl"
chmod +x "$TMP/bin/curl"
export PATH="$TMP/bin" FIXTURES="$TMP/fixtures" HOME="$TMP/home"
unset GITHUB_TOKEN GH_TOKEN PNPM_HOME SLICC_PAGE_LOOPBACK
for cmd in git gh tar unzip rsync python perl; do
  if command -v "$cmd" >/dev/null; then echo "FAIL: $cmd is not hidden"; exit 1; fi
done
"$ROOT_DIR/upskill" test/repo --skill demo --path ./skills/demo/ --dest "$TMP/installed"
test -f "$TMP/installed/demo/SKILL.md"
test -f "$TMP/installed/demo/.hidden"
test -x "$TMP/installed/demo/run.sh"
test -L "$TMP/installed/demo/link"
printf '\000\001\377' > "$TMP/expected.bin"
cmp "$TMP/expected.bin" "$TMP/installed/demo/data.bin"
[[ "$(readlink "$TMP/installed/demo/link")" == run.sh ]]
grep -q '"sha": "commit-sha"' "$TMP/installed/demo/.upskill"
grep -q '"path": "skills/demo"' "$TMP/installed/demo/.upskill"
grep -q '"link"' "$TMP/installed/demo/.upskill"
"$ROOT_DIR/upskill" list --dest "$TMP/installed" > "$TMP/marker-list.log"
grep -q 'test/repo@commit-' "$TMP/marker-list.log"
"$ROOT_DIR/upskill" info demo --dest "$TMP/installed" > "$TMP/marker-info.log"
grep -q 'Installed from: github:test/repo' "$TMP/marker-info.log"
grep -q '/commits/HEAD$' "$FIXTURES/requests"
if grep -q -e '/repos/test/repo$' -e '/contents/' -e '/git/blobs/' -e '/other/' "$FIXTURES/requests"; then echo 'FAIL: unneeded or per-file API requests'; exit 1; fi
SLICC_PAGE_LOOPBACK=1 "$ROOT_DIR/upskill" test/repo@main --skill demo
SLICC_PAGE_LOOPBACK=1 "$ROOT_DIR/upskill" read demo > "$TMP/read.log"
grep -q 'Portable fixture' "$TMP/read.log"
SLICC_PAGE_LOOPBACK=1 "$ROOT_DIR/upskill" list > "$TMP/local-list.log"
grep -q '.pi/agent/skills' "$TMP/local-list.log"
test -f "$HOME/.pi/agent/skills/demo/SKILL.md"
SLICC_PAGE_LOOPBACK=1 "$ROOT_DIR/upskill" test/repo@main --skill demo --dest "$TMP/explicit"
test -f "$TMP/explicit/demo/SKILL.md"
"$ROOT_DIR/upskill" test/repo@main --list > "$TMP/list.log"
grep -q 'Available skills' "$TMP/list.log"
GITHUB_TOKEN=test-primary GH_TOKEN=test-secondary EXPECT_AUTH=test-primary "$ROOT_DIR/upskill" test/repo@main --list >/dev/null
GH_TOKEN=test-secondary EXPECT_AUTH=test-secondary "$ROOT_DIR/upskill" test/repo@main --list >/dev/null
for scenario in rate denied truncated unsafe; do
  if API_SCENARIO="$scenario" "$ROOT_DIR/upskill" test/repo@main --all > "$TMP/$scenario.log" 2>&1; then
    echo "FAIL: $scenario should fail"; exit 1
  fi
done
grep -q 'GITHUB_TOKEN or GH_TOKEN' "$TMP/rate.log"
grep -q 'access denied' "$TMP/denied.log"
grep -q 'truncated' "$TMP/truncated.log"
grep -q 'Unsafe path' "$TMP/unsafe.log"
if "$ROOT_DIR/upskill" test/repo@main --path ../escape --all >/dev/null 2>&1; then exit 1; fi
if "$ROOT_DIR/upskill" test/repo@main --path missing/demo --all > "$TMP/missing.log" 2>&1; then exit 1; fi
grep -q 'skills/demo' "$TMP/missing.log"
# search: ai-ecoverse/skills only in SLICC or with a jsh runtime, and listed first
: > "$FIXTURES/requests"
if "$ROOT_DIR/upskill" search portable > "$TMP/search-plain.log" 2>&1; then echo 'FAIL: search without SLICC should not find ecoverse'; exit 1; fi
if grep -q 'ai-ecoverse/skills' "$FIXTURES/requests"; then echo 'FAIL: ecoverse searched outside SLICC'; exit 1; fi
grep -q 'Tessl registry unavailable' "$TMP/search-plain.log"
SLICC_PAGE_LOOPBACK=1 "$ROOT_DIR/upskill" search "portable fixture" > "$TMP/search-slicc.log" 2>&1
grep -Eq '^  demo +\[ecoverse\] +ai-ecoverse/skills$' "$TMP/search-slicc.log"
grep -q 'upskill ai-ecoverse/skills --skill <name>' "$TMP/search-slicc.log"
if grep -q '/other/SKILL.md' "$FIXTURES/requests"; then echo 'FAIL: ecoverse search fetched outside skills/'; exit 1; fi
SLICC_PAGE_LOOPBACK=1 "$ROOT_DIR/upskill" search nomatch > "$TMP/search-none.log" 2>&1
grep -q 'No results found' "$TMP/search-none.log"
printf '#!/usr/bin/env bash\n' > "$TMP/bin/jsh"
chmod +x "$TMP/bin/jsh"
"$ROOT_DIR/upskill" search demo > "$TMP/search-jsh.log" 2>&1
grep -q '\[ecoverse\]' "$TMP/search-jsh.log"
if API_SCENARIO=denied "$ROOT_DIR/upskill" search demo > "$TMP/search-down.log" 2>&1; then echo 'FAIL: search with every source down should fail'; exit 1; fi
grep -q 'All sources failed' "$TMP/search-down.log"
rm "$TMP/bin/jsh"
export PNPM_HOME="$TMP/pnpm"
export PATH="$PATH:$PNPM_HOME/bin"
mkdir -p "$TMP/desktop" "$TMP/desktop-bin"
rm -rf "$HOME/.pi/agent/skills/demo"
(cd "$TMP/desktop" && "$ROOT_DIR/upskill" test/repo@main --skill demo)
test -f "$TMP/desktop/.agents/skills/demo/SKILL.md"
test ! -e "$HOME/.pi/agent/skills/demo"
cat > "$TMP/desktop-bin/curl" <<'DESKTOP_CURL'
#!/usr/bin/env bash
printf '%s\n' "$@" >> "$FIXTURES/desktop-installer-requests"
DESKTOP_CURL
for cmd in mkdir chmod; do
  printf '#!/usr/bin/env bash\nexit 0\n' > "$TMP/desktop-bin/$cmd"
done
chmod +x "$TMP/desktop-bin/"*
PATH="$TMP/desktop-bin:$PATH" bash "$ROOT_DIR/install.sh"
if [[ $EUID -eq 0 ]]; then desktop_prefix=/usr/local; else desktop_prefix="$HOME/.local"; fi
grep -Fxq "$desktop_prefix/bin/upskill" "$FIXTURES/desktop-installer-requests"
if grep -Fq "$PNPM_HOME/bin" "$FIXTURES/desktop-installer-requests"; then exit 1; fi
rm "$TMP/bin/uname"
cat > "$TMP/bin/uname" <<'UNAME'
#!/usr/bin/env bash
printf 'Emscripten\n'
UNAME
chmod +x "$TMP/bin/uname"
curl -fsSL https://raw.githubusercontent.com/ai-ecoverse/gh-upskill/main/install.sh | bash
[[ "$(command -v upskill)" == "$PNPM_HOME/bin/upskill" ]]
SLICC_PAGE_LOOPBACK=1 bash "$ROOT_DIR/install.sh"
[[ "$(command -v upskill)" == "$PNPM_HOME/bin/upskill" ]]
rm -rf "$HOME/.pi/agent/skills/demo"
upskill test/repo@main --skill demo
test -f "$HOME/.pi/agent/skills/demo/SKILL.md"
upskill test/repo@main --skill demo --dest "$TMP/from-installer"
test -f "$TMP/from-installer/demo/SKILL.md"
bash "$ROOT_DIR/install.sh" --prefix "$TMP/prefix"
test -x "$TMP/prefix/bin/upskill"
rm "$TMP/bin/jq"
cat > "$TMP/bin/unzip" <<'UNZIP'
#!/usr/bin/env bash
set -e
case "$1" in
  -l) printf '%s\n' 'Archive: fixture' 'Length Date Time Name' '------ ---- ---- ----' '1 2026-10-09 00:00 fixture-main/demo/SKILL.md' ;;
  -q)
    mkdir -p "$4/fixture-main/demo"
    cp "$FIXTURES/SKILL.md" "$4/fixture-main/demo/SKILL.md"
    ;;
  *) exit 1 ;;
esac
UNZIP
chmod +x "$TMP/bin/unzip"
upskill test/repo@main --skill demo --dest "$TMP/zip-without-jq"
test -f "$TMP/zip-without-jq/demo/SKILL.md"
grep -q '"sha": "commit-sha"' "$TMP/zip-without-jq/demo/.upskill"
"$ROOT_DIR/upskill" list --dest "$TMP/zip-without-jq" > "$TMP/zip-list.log"
grep -q 'test/repo@commit-' "$TMP/zip-list.log"
grep -q 'codeload.github.com/test/repo/' "$FIXTURES/requests"
echo 'PORTABLE TESTS PASSED'

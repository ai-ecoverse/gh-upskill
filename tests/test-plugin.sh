#!/usr/bin/env bash
set -Eeo pipefail
IFS=$'\n\t'
ROOT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
UPSKILL="${UPSKILL:-$ROOT_DIR/upskill}"
SRC="$ROOT_DIR/tests/fixtures/plugin-repos"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

C1=1111111111111111111111111111111111111111
C2=2222222222222222222222222222222222222222
FIX="$TMP/fixtures"
mkdir -p "$TMP/bin" "$TMP/bin-jq" "$TMP/bin-unzip" "$FIX"

mkrepo() {
  local repo="$1" sha="$2" from="$3"
  mkdir -p "$FIX/$repo/commits/$sha"
  cp -R "$from/." "$FIX/$repo/commits/$sha/"
  printf '%s\n' "$sha" >> "$FIX/$repo/order"
  printf '%s' "$C1" > "$FIX/$repo/head"
}
set_head() { printf '%s' "$2" > "$FIX/$1/head"; }

for repo in spec vendor multi plain; do
  mkrepo "$repo" "$C1" "$SRC/$repo"
done

mkrepo spec "$C2" "$SRC/spec"
S2="$FIX/spec/commits/$C2"
rm "$S2/skills/deploy/scripts/rollback.sh" "$S2/hooks.json"
printf '#!/usr/bin/env bash\necho rollback v2\n' > "$S2/skills/deploy/scripts/rollback"
chmod 755 "$S2/skills/deploy/scripts/rollback"
printf -- '---\nname: summarize\ndescription: Summarize a document\n---\nSummarize v2\n' > "$S2/skills/summarize/SKILL.md"
sed 's|https://deploy.example.test/mcp|https://deploy-v2.example.test/mcp|' "$SRC/spec/mcp.json" > "$S2/mcp.json"
sed 's|"1.0.0"|"1.1.0"|' "$SRC/spec/plugin.json" > "$S2/plugin.json"

mkrepo vendor "$C2" "$SRC/vendor"
V2="$FIX/vendor/commits/$C2"
rm -r "$V2/.cursor-plugin"
sed 's|mcp-relay|mcp-relay-v2|' "$SRC/vendor/.mcp.json" > "$V2/.mcp.json"
sed 's|"0.2.0"|"0.3.0"|' "$SRC/vendor/.grok-plugin/plugin.json" > "$V2/.grok-plugin/plugin.json"
printf '*.png binary\n*.jpg binary\n' > "$V2/.gitattributes"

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
output="/dev/stdout" url="" write_status=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    -o) output="$2"; shift 2 ;;
    -H) shift 2 ;;
    -w) write_status=1; shift 2 ;;
    -*) shift ;;
    *) url="$1"; shift ;;
  esac
done
printf '%s\n' "$url" >> "$FIXTURES/requests"
status=200
query_param() { printf '%s' "$url" | sed -n "s/.*[?&]$1=\([^&]*\).*/\1/p" | sed 's/%2F/\//g'; }
case "$url" in
  https://api.github.com/repos/test/*)
    rest="${url#https://api.github.com/repos/test/}"
    repo="${rest%%[/?]*}"
    rest="${rest#"$repo"}"
    R="$FIXTURES/$repo"
    if [[ ! -d "$R" ]]; then
      printf '{"message":"Not Found"}' > "$output"; status=404
    else
      head_sha=$(cat "$R/head")
      index_of() { grep -nx "$1" "$R/order" | cut -d: -f1 || true; }
      case "$rest" in
        "") printf '{"default_branch":"main"}' > "$output" ;;
        /commits\?*)
          path=$(query_param path) ref=$(query_param sha)
          [[ -n "$ref" && "$ref" != main ]] || ref=$head_sha
          upto=$(index_of "$ref")
          if [[ -z "$upto" ]]; then printf '{"message":"No commit found"}' > "$output"; status=422
          else
            sha="" prev=""
            while IFS= read -r c; do
              if [[ -z "$sha" ]] || ! diff -r "$R/commits/$prev/$path" "$R/commits/$c/$path" >/dev/null 2>&1; then sha=$c; fi
              prev=$c
            done < <(head -n "$upto" "$R/order")
            printf '[{"sha":"%s"}]' "$sha" > "$output"
          fi ;;
        /commits/*)
          ref="${rest#/commits/}"
          [[ "$ref" != main && "$ref" != HEAD ]] || ref=$head_sha
          if [[ -d "$R/commits/$ref" ]]; then printf '{"sha":"%s"}' "$ref" > "$output"
          else printf '{"message":"No commit found"}' > "$output"; status=422; fi ;;
        /git/trees/*)
          sha="${rest#/git/trees/}"; sha="${sha%%\?*}"
          (cd "$R/commits/$sha" && find . -mindepth 1 | sed 's|^\./||' | sort | while IFS= read -r p; do
            if [[ -d "$p" ]]; then printf '{"path":"%s","type":"tree"}\n' "$p"
            elif [[ -x "$p" ]]; then printf '{"path":"%s","type":"blob","mode":"100755"}\n' "$p"
            else printf '{"path":"%s","type":"blob","mode":"100644"}\n' "$p"; fi
          done) | jq -s --arg sha "$sha" '{sha: $sha, truncated: false, tree: .}' > "$output" ;;
        /contents/*)
          path="${rest#/contents/}"; ref="${path##*\?ref=}"; path="${path%%\?*}"
          if [[ -n "${FAIL_ONCE:-}" && "$repo/$path" == "$FAIL_ONCE" && ! -e "$FIXTURES/failed-once" ]]; then
            : > "$FIXTURES/failed-once"
            printf '{"message":"Server Error"}' > "$output"; status=500
          else
            cat "$R/commits/$ref/$path" > "$output"
          fi ;;
        *) printf '{"message":"unexpected URL"}' > "$output"; status=404 ;;
      esac
    fi ;;
  https://raw.githubusercontent.com/test/*)
    rest="${url#https://raw.githubusercontent.com/test/}"; repo="${rest%%/*}"; rest="${rest#*/}"; ref="${rest%%/*}"; path="${rest#*/}"
    if [[ -n "${FAIL_ONCE:-}" && "$repo/$path" == "$FAIL_ONCE" && ! -e "$FIXTURES/failed-once-raw" ]]; then
      : > "$FIXTURES/failed-once-raw"
      printf 'Server Error' > "$output"; status=500
    elif [[ -f "$FIXTURES/$repo/commits/$ref/$path" ]]; then
      cat "$FIXTURES/$repo/commits/$ref/$path" > "$output"
    else
      printf '404: Not Found' > "$output"; status=404
    fi ;;
  https://codeload.github.com/test/*/zip/HEAD | https://codeload.github.com/test/*/zip/refs/heads/main)
    repo="${url#https://codeload.github.com/test/}"; repo="${repo%%/*}"
    if [[ -d "$FIXTURES/$repo" ]]; then printf '%s %s' "$repo" "$(cat "$FIXTURES/$repo/head")" > "$output"
    else printf 'Not Found' > "$output"; status=404; fi ;;
  *) printf '{"message":"unexpected URL"}' > "$output"; status=404 ;;
esac
if [[ -n "$write_status" ]]; then printf '%s' "$status"; fi
CURL

cat > "$TMP/bin-unzip/unzip" <<'UNZIP'
#!/usr/bin/env bash
set -e
PATH="$HOST_PATH"
mode="$1" zip="$2"
read -r repo sha < "$zip" || true
case "$mode" in
  -l) printf '%s\n' 'Archive: x' ' Length Date Time Name' '------' '1 2026-01-01 00:00 repo-main/LICENSE' ;;
  -z) printf 'Archive:  %s\n%s\n' "$zip" "$sha" ;;
  -q) mkdir -p "$4/repo-main" && cp -R "$FIXTURES/$repo/commits/$sha/." "$4/repo-main/" ;;
  *) exit 1 ;;
esac
UNZIP

cat > "$TMP/bin/mv" <<'MV'
#!/usr/bin/env bash
PATH="$HOST_PATH"
last="${!#}"
if [[ -e "$last" && ! -d "$last" ]]; then
  printf "mv: '%s' and '%s' are the same file\n" "$1" "$last" >&2
  exit 1
fi
exec mv "$@"
MV

for cmd in uname bash cat chmod cp dirname basename find head awk sed mkdir mktemp rm grep wc tr ln cmp readlink ls; do
  ln -s "$(command -v "$cmd")" "$TMP/bin/$cmd"
done
for cmd in tail rmdir date sort cut env stat; do
  ln -s "$(command -v "$cmd")" "$TMP/bin-unzip/$cmd"
done
ln -s "$(command -v jq)" "$TMP/bin-jq/jq"
chmod +x "$TMP/bin/curl" "$TMP/bin/mv" "$TMP/bin-unzip/unzip"

export HOST_PATH="$PATH" FIXTURES="$FIX"
unset GITHUB_TOKEN GH_TOKEN PNPM_HOME SLICC_PAGE_LOOPBACK
API_PATH="$TMP/bin:$TMP/bin-jq"
ZIP_PATH="$TMP/bin:$TMP/bin-unzip"
JQ="$(command -v jq)"
MODE=api

FAILED=() PASSED=0
fail() { printf '    FAIL: %s\n' "$*" >&2; return 1; }
up() {
  if [[ "$MODE" == zip ]]; then PATH="$ZIP_PATH" "$UPSKILL" "$@"; else PATH="$API_PATH" "$UPSKILL" "$@"; fi
}
mj() { "$JQ" -r "$1" "$2/.upskill"; }
has() { grep -Fq -- "$2" "$1" || fail "$1 lacks: $2"; }
lacks() { if grep -Fq -- "$2" "$1"; then fail "$1 has: $2"; fi; }
same_tree() { diff -r -x .upskill "$1" "$2" || fail "$2 differs from $1"; }
check() {
  local name="$1" mode="$2"
  shift 2
  printf 'Test: %s (%s) ... ' "$name" "$mode"
  local repo
  for repo in "$FIX"/*/; do [[ ! -f "$repo/head" ]] || printf '%s' "$C1" > "$repo/head"; done
  : > "$FIX/requests"
  local dir="$TMP/case-$((PASSED + ${#FAILED[@]}))" rc
  mkdir -p "$dir/home" "$dir/work"
  set +e
  HOME="$dir/home" MODE="$mode"
  (cd "$dir/work" && set -e && "$@") > "$dir.log" 2>&1
  rc=$?
  set -e
  if [[ $rc -eq 0 ]] && ! grep -q '    FAIL:' "$dir.log"; then
    PASSED=$((PASSED + 1))
    echo ok
  else
    FAILED+=("$name ($mode)")
    echo FAILED
    sed 's/^/    /' "$dir.log"
  fi
}

t_spec_install() {
  up test/spec --all --dest D
  local P=D/acme.tools
  same_tree "$SRC/spec" "$P"
  test -x "$P/skills/deploy/scripts/rollback.sh" || fail "rollback.sh not executable"
  [[ "$(mj .kind "$P")" == github ]] || fail "kind"
  [[ "$(mj .type "$P")" == plugin ]] || fail "type"
  [[ "$(mj .plugin "$P")" == acme.tools ]] || fail "plugin"
  [[ "$(mj .source "$P")" == test/spec ]] || fail "source"
  [[ "$(mj .path "$P")" == "" ]] || fail "path: $(mj .path "$P")"
  [[ "$(mj .sha "$P")" == "$C1" ]] || fail "sha"
  [[ "$(mj '.files | sort | join(",")' "$P")" == "LICENSE,assets/icon.png,hooks.json,mcp.json,plugin.json,skills/deploy/SKILL.md,skills/deploy/scripts/rollback.sh,skills/summarize/SKILL.md" ]] || fail "files: $(mj '.files | join(",")' "$P")"
  test ! -e D/summarize || fail "a plugin skill was installed separately"
  test ! -e .agents || fail "created .agents in the project"
}

t_spec_default_dest() {
  up test/spec --all
  local P="$HOME/.agents/plugins/acme.tools"
  same_tree "$SRC/spec" "$P"
  test ! -e .agents || fail "created .agents in the project"
  up test/spec --plugin acme.tools 2> again.log
  has again.log "Updated plugin: acme.tools"
  (cd "$HOME" && find . -type f -o -type l) | sort > home.txt
  if grep -v '^\./\.agents/plugins/acme\.tools/' home.txt; then fail "upskill wrote files outside the plugin folder"; fi
}

t_spec_list() {
  up test/spec --list > out.log
  has out.log "Available plugins in repository"
  has out.log "acme.tools"
  has out.log "(plugin.json)"
  has out.log "Summarize and deploy with Acme"
  has out.log "summarize (skills/summarize/SKILL.md)"
  has out.log "deploy (skills/deploy/SKILL.md)"
  has out.log "MCP servers (mcp.json):"
  has out.log "local-validator  ./bin/validator --data \${PLUGIN_DATA}/validator (stdio)"
  has out.log "deployment-api  https://deploy.example.test/mcp (streamable-http)"
  has out.log "writes no MCP client configuration"
  has out.log "--plugin acme.tools"
  test ! -e "$HOME/.agents" || fail "--list installed something"
  test ! -e .agents || fail "--list installed something"
}

t_vendor_install() {
  up test/vendor --list > out.log
  has out.log "fal-demo"
  has out.log "(.grok-plugin/plugin.json)"
  has out.log "fal-media (skills/fal-media/SKILL.md)"
  has out.log "product-ad (skills/product-ad/SKILL.md)"
  has out.log "MCP servers (.mcp.json):"
  has out.log "fal  https://mcp.fal.example.test/mcp-relay (http)"
  up test/vendor --all --dest D
  same_tree "$SRC/vendor" D/fal-demo
  [[ "$(mj .plugin D/fal-demo)" == fal-demo ]] || fail "plugin"
  mj '.files[]' D/fal-demo > files.txt
  has files.txt ".grok-plugin/plugin.json"
  has files.txt ".cursor-plugin/plugin.json"
  has files.txt ".mcp.json"
  test ! -e D/fal-media || fail "a plugin skill was installed separately"
}

t_no_manifest() {
  up test/plain --list > out.log
  has out.log "Available skills in repository"
  has out.log "(skills/plain/SKILL.md)"
  lacks out.log "Available plugins"
  lacks out.log "MCP"
  up test/plain --all --dest D
  test -f D/plain/SKILL.md || fail "skill not installed"
  [[ "$(mj .skill D/plain)" == plain ]] || fail "skill"
  [[ "$(mj '.type // "none"' D/plain)" == none ]] || fail "skill marker has a type"
  [[ "$(mj .path D/plain)" == skills/plain ]] || fail "path"
  test ! -e "$HOME/.agents" || fail "created ~/.agents"
  if up test/plain > none.log 2>&1; then fail "no selection should fail"; fi
  has none.log "Please specify which skills to install"
  if up test/plain --plugin plain > p.log 2>&1; then fail "--plugin on a repo without plugins should fail"; fi
  has p.log "No plugins found in repository"
}

t_no_plugin() {
  up test/spec --no-plugin --list > out.log
  has out.log "Available skills in repository"
  lacks out.log "Available plugins"
  up test/spec --no-plugin --all --dest D
  test -f D/summarize/SKILL.md || fail "summarize missing"
  test -x D/deploy/scripts/rollback.sh || fail "deploy script missing"
  test ! -e D/acme.tools || fail "--no-plugin installed the plugin"
  [[ "$(mj .path D/deploy)" == skills/deploy ]] || fail "path"
  [[ "$(mj .skill D/deploy)" == deploy ]] || fail "skill"
  test ! -e "$HOME/.agents/plugins" || fail "--no-plugin created ~/.agents/plugins"
}

t_skill_against_plugin() {
  up test/vendor --skill fal-media --dest D
  test -f D/fal-media/SKILL.md || fail "fal-media missing"
  test ! -e D/fal-demo || fail "--skill installed the plugin"
  test ! -e D/product-ad || fail "--skill installed another skill"
  [[ "$(mj .path D/fal-media)" == skills/fal-media ]] || fail "path"
}

t_multi() {
  up test/multi --list > out.log
  has out.log "alpha"
  has out.log "(plugins/alpha/plugin.json)"
  has out.log "(plugins/beta/.claude-plugin/plugin.json)"
  has out.log "Beta plugin"
  has out.log "a1 (skills/a1/SKILL.md)"
  has out.log "beta-server  npx -y beta-mcp"
  has out.log "Found 3 plugin(s)"
  has out.log "(config/nested/plugin.json)"
  has out.log "Skills outside plugins"
  has out.log "(skills/loose/SKILL.md)"
  lacks out.log "tile-basic"
  lacks out.log "Internal Tool"
  if up test/multi --dest D > none.log 2>&1; then fail "no selection should fail"; fi
  has none.log "Please specify which plugins to install using --plugin or --all"
  has none.log "alpha"
  test ! -e D || fail "no selection installed something"
  up test/multi --all --dest D
  test -f D/alpha/plugin.json || fail "alpha missing"
  test -f D/alpha/skills/a1/SKILL.md || fail "alpha skill missing"
  test -f D/beta/.claude-plugin/plugin.json || fail "beta missing"
  test -f D/beta/.mcp.json || fail "beta .mcp.json missing"
  test -f D/loose/SKILL.md || fail "skill outside the plugins missing"
  test -f D/nested-ok/plugin.json || fail "valid plugin below a nameless plugin.json missing"
  test -f D/alpha/internal/plugin.json || fail "manifest inside a plugin not kept"
  for d in a1 b1 basic config tile-basic; do test ! -e "D/$d" || fail "D/$d installed"; done
  [[ "$(mj .path D/alpha)" == plugins/alpha ]] || fail "alpha path"
  [[ "$(mj .path D/beta)" == plugins/beta ]] || fail "beta path"
  [[ "$(mj .skill D/loose)" == loose ]] || fail "loose marker"
}

t_multi_select() {
  up test/multi --plugin beta --dest D
  test -d D/beta || fail "beta missing"
  test ! -e D/alpha || fail "alpha installed"
  test ! -e D/loose || fail "--plugin installed a loose skill"
  up test/multi --plugin alpha --dest A > alpha.log 2>&1
  lacks alpha.log "Invalid plugin name"
  test -f A/alpha/internal/plugin.json || fail "--plugin alpha: inner manifest not installed"
  up test/multi --plugin alpha --plugin beta --dest E
  test -d E/alpha || fail "repeated --plugin: alpha missing"
  test -d E/beta || fail "repeated --plugin: beta missing"
  test ! -e E/loose || fail "--plugin installed a loose skill"
  if up test/multi --plugin nope --dest F 2> nope.log; then fail "unknown plugin should fail"; fi
  has nope.log "Plugin not found: nope"
  test ! -e F || fail "unknown plugin installed something"
  up test/multi --path plugins/alpha --all --dest G
  test -f G/alpha/plugin.json || fail "--path to a plugin"
  [[ "$(ls G)" == alpha ]] || fail "--path installed: $(ls G)"
}

t_flag_conflicts() {
  local args
  for args in "--no-plugin" "--skill a1" "--all" "--list"; do
    IFS=' ' read -r -a extra <<<"$args"
    if up test/multi --plugin alpha "${extra[@]}" --dest D 2> err.log; then fail "--plugin with $args should fail"; fi
    has err.log "mutually exclusive"
  done
  test ! -e D || fail "a conflicting call installed something"
}

t_update_spec() {
  up test/spec --all --dest D
  local P=D/acme.tools
  printf 'SECRET=1\n' > "$P/.env"
  printf 'notes\n' > "$P/notes.txt"
  printf 'state\n' > "$P/skills/deploy/.state"
  set_head spec "$C2"
  up outdated --dest D > out.log
  grep -Eq '^ *acme\.tools +1111111 +2222222' out.log || fail "outdated: $(cat out.log)"
  up update acme.tools --dest D
  test ! -e "$P/skills/deploy/scripts/rollback.sh" || fail "file dropped upstream still present"
  test ! -e "$P/hooks.json" || fail "hooks.json dropped upstream still present"
  test -x "$P/skills/deploy/scripts/rollback" || fail "new script missing"
  has "$P/skills/summarize/SKILL.md" "Summarize v2"
  has "$P/mcp.json" "deploy-v2.example.test"
  has "$P/plugin.json" '"1.1.0"'
  has "$P/.env" "SECRET=1"
  has "$P/notes.txt" "notes"
  has "$P/skills/deploy/.state" "state"
  [[ "$(mj .sha "$P")" == "$C2" ]] || fail "sha"
  [[ "$(mj .type "$P")" == plugin ]] || fail "type lost"
  mj '.files[]' "$P" > files.txt
  lacks files.txt "hooks.json"
  lacks files.txt ".env"
  up outdated --dest D > after.log
  lacks after.log "acme.tools  "
  up list --dest D > list.log
  has list.log "Installed plugins"
  has list.log "test/spec@2222222"
  if grep -Eq '^ +(summarize|deploy) ' list.log; then fail "plugin skills listed as skills: $(cat list.log)"; fi
  up info acme.tools --dest D > info.log
  has info.log "Plugin: acme.tools (Acme Tools)"
  has info.log "Manifest: plugin.json"
  has info.log "Installed from: github:test/spec"
  has info.log "Commit: 2222222"
  has info.log "deployment-api  https://deploy-v2.example.test/mcp (streamable-http)"
  has info.log "summarize (skills/summarize/SKILL.md)"
}

t_update_vendor_dotfiles() {
  up test/vendor --all --dest D
  local P=D/fal-demo
  printf 'cache\n' > "$P/.fal-cache"
  set_head vendor "$C2"
  up update --all --dest D
  has "$P/.mcp.json" "mcp-relay-v2"
  has "$P/.grok-plugin/plugin.json" '"0.3.0"'
  test ! -e "$P/.cursor-plugin/plugin.json" || fail ".cursor-plugin dropped upstream still present"
  has "$P/.fal-cache" "cache"
  lacks "$P/.gitattributes" "jpg"
  [[ "$(mj .sha "$P")" == "$C2" ]] || fail "sha"
}

t_default_location_update() {
  up test/spec --all
  local P="$HOME/.agents/plugins/acme.tools"
  up list > list.log
  has list.log "Installed plugins"
  has list.log "personal (~/.agents/plugins)"
  has list.log " ~/.agents/plugins/acme.tools"
  up info acme.tools > info.log
  has info.log "Plugin: acme.tools"
  set_head spec "$C2"
  up outdated > out.log
  has out.log "acme.tools"
  up update --all
  has "$P/skills/summarize/SKILL.md" "Summarize v2"
  up update acme.tools 2> current.log
  has current.log "acme.tools is up to date"
}

t_unmarked_and_force() {
  mkdir -p D/acme.tools
  printf 'mine\n' > D/acme.tools/mine.txt
  up test/spec --all --dest D 2> skip.log
  has skip.log "Skipped plugin: acme.tools"
  test ! -e D/acme.tools/plugin.json || fail "unmarked folder was changed"
  if up update acme.tools --dest D 2> upd.log; then fail "update of an unmarked plugin should fail"; fi
  has upd.log "marker"
  up test/spec --all --dest D --force
  test -f D/acme.tools/plugin.json || fail "--force did not install"
  test ! -e D/acme.tools/mine.txt || fail "--force kept the old folder"
}

bad_repo() {
  rm -rf "$FIX/bad" "$TMP/bad-src"
  mkdir -p "$TMP/bad-src/skills/s" "$TMP/bad-src/$(dirname "$1")"
  printf '%s\n' "$2" > "$TMP/bad-src/$1"
  printf -- '---\nname: s\ndescription: s\n---\ns\n' > "$TMP/bad-src/skills/s/SKILL.md"
  mkrepo bad "$C1" "$TMP/bad-src"
}

t_collision() {
  rm -rf "$FIX/clash" "$TMP/clash-src"
  mkdir -p "$TMP/clash-src/plugins/tools/skills/t1" "$TMP/clash-src/skills/tools"
  printf '{\n  "name": "tools"\n}\n' > "$TMP/clash-src/plugins/tools/plugin.json"
  printf -- '---\nname: t1\ndescription: t1\n---\nt1\n' > "$TMP/clash-src/plugins/tools/skills/t1/SKILL.md"
  printf -- '---\nname: tools\ndescription: loose tools\n---\nloose\n' > "$TMP/clash-src/skills/tools/SKILL.md"
  mkrepo clash "$C1" "$TMP/clash-src"
  if up test/clash --all --dest D > err.log 2>&1; then fail "plugin and skill with the same folder name were both accepted"; fi
  has err.log 'would both install to D/tools'
  test ! -e D || fail "the collision installed something"
  up test/clash --all
  test -f "$HOME/.agents/plugins/tools/plugin.json" || fail "plugin missing with separate destinations"
  test -f .agents/skills/tools/SKILL.md || fail "skill missing with separate destinations"
  up test/clash --plugin tools --dest E
  up test/clash --no-plugin --skill tools --dest E 2> skip.log
  has skip.log "holds an installed plugin"
  test -f E/tools/plugin.json || fail "skill install overwrote the plugin"
  [[ "$(mj .type E/tools)" == plugin ]] || fail "plugin marker replaced"
}

t_invalid_names() {
  local long name
  long=$(printf 'a%.0s' {1..65})
  for name in 'My-Plugin' '-start' 'end-' 'has--double' 'too.many..dots' '' '../escape' 'a/b' '.hidden' "$long" 'sp ace' 'tab\tname'; do
    bad_repo plugin.json "{\"name\": \"$name\"}"
    if up test/bad --all --dest D > err.log 2>&1; then fail "name '$name' was accepted"; fi
    has err.log "Invalid plugin name"
    has err.log "--no-plugin"
    test ! -e D || fail "name '$name' installed something"
    if [[ -e escape || -e ../escape || -e "$HOME/.agents" ]]; then fail "name '$name' wrote outside"; fi
  done
  up test/bad --no-plugin --all --dest D
  test -f D/s/SKILL.md || fail "--no-plugin with an invalid manifest"
  rm -rf D
  bad_repo plugins/x/.claude-plugin/plugin.json '{"name": "../../x"}'
  if up test/bad --all --dest D > err.log 2>&1; then fail "vendor manifest with ../../x was accepted"; fi
  has err.log "Invalid plugin name"
  bad_repo plugin.json '{"description": "no name"}'
  if up test/bad --all --dest D > err.log 2>&1; then fail "manifest without a name was accepted"; fi
  has err.log 'has no "name"'
  bad_repo plugin.json 'not json'
  if up test/bad --all --dest D > err.log 2>&1; then fail "manifest that is not JSON was accepted"; fi
  has err.log "not a JSON object"
  bad_repo plugin.json '{"name": "\u0067ood"}'
  up test/bad --all --dest D
  test -f D/good/plugin.json || fail "escaped name not decoded"
  rm -rf D
  bad_repo plugin.json '{"name": "caf\u00e9"}'
  if up test/bad --all --dest D > err.log 2>&1; then fail "a decoded non-ASCII name was accepted"; fi
  has err.log "Invalid plugin name"
  test ! -e D || fail "a non-ASCII name installed something"
  bad_repo plugin.json '{"name": "a", "name2": "ok"}'
  up test/bad --all --dest D
  test -f D/a/plugin.json || fail "valid one-letter name refused"
}

t_update_cache_key() {
  local repo
  for repo in foo-bar foo_bar; do
    rm -rf "${FIX:?}/$repo" "$TMP/$repo-src"
    mkdir -p "$TMP/$repo-src/skills/x" "$TMP/$repo-src/skills/y"
    printf -- '---\nname: x\ndescription: x\n---\nx from %s\n' "$repo" > "$TMP/$repo-src/skills/x/SKILL.md"
    printf -- '---\nname: y\ndescription: y\n---\ny from %s\n' "$repo" > "$TMP/$repo-src/skills/y/SKILL.md"
    mkrepo "$repo" "$C1" "$TMP/$repo-src"
  done
  up test/foo-bar --skill x --dest D
  up test/foo_bar --skill y --dest D
  up update --all --force --dest D
  has D/x/SKILL.md "x from foo-bar"
  has D/y/SKILL.md "y from foo_bar"
  [[ "$(mj .source D/y)" == test/foo_bar ]] || fail "y source"
}

t_update_after_failed_download() {
  up test/spec --plugin acme.tools --dest D
  up test/spec --skill deploy --dest D
  rm -f "$FIX/failed-once" "$FIX/failed-once-raw"
  if FAIL_ONCE=spec/skills/deploy/scripts/rollback.sh up update --all --force --dest D > upd.log 2>&1; then fail "update with a failed download succeeded"; fi
  test -e "$FIX/failed-once-raw" || fail "the failing raw download was never requested"
  test -e "$FIX/failed-once" || fail "the failing download was never retried through the API"
  has upd.log "HTTP 500"
  cmp "$SRC/spec/skills/deploy/scripts/rollback.sh" D/deploy/scripts/rollback.sh || fail "the skill got the failed download"
  lacks D/deploy/scripts/rollback.sh "Server Error"
  test -x D/deploy/scripts/rollback.sh || fail "rollback.sh not executable"
}

scaled_repo() {
  local n="$1" i src="$TMP/scale-src-$1"
  rm -rf "$FIX/scale$n" "$src"
  mkdir -p "$src"
  printf '{\n  "name": "scale"\n}\n' > "$src/plugin.json"
  printf '{\n  "mcpServers": {"scale": {"url": "https://scale.example.test/mcp"}}\n}\n' > "$src/mcp.json"
  for ((i = 1; i <= n; i++)); do
    mkdir -p "$src/skills/s$i/scripts"
    printf -- '---\nname: s%s\ndescription: |\n  Skill %s\n  in two lines\n---\ns\n' "$i" "$i" > "$src/skills/s$i/SKILL.md"
    printf '#!/usr/bin/env bash\necho %s\n' "$i" > "$src/skills/s$i/scripts/run.sh"
    chmod 755 "$src/skills/s$i/scripts/run.sh"
    printf 'notes %s\n' "$i" > "$src/skills/s$i/notes.txt"
  done
  mkrepo "scale$n" "$C1" "$src"
}

counted() {
  local log="$1" bin="$TMP/bin-count" f
  shift
  if [[ ! -d "$bin" ]]; then
    mkdir -p "$bin"
    for f in "$TMP/bin"/* "$TMP/bin-jq"/*; do
      printf '#!%s\nprintf "%%s\\n" %s >> "%sCOUNT_LOG"\nexec %s "%s@"\n' "$(command -v bash)" "${f##*/}" '$' "$f" '$' > "$bin/${f##*/}"
      chmod +x "$bin/${f##*/}"
    done
  fi
  : > "$log"
  COUNT_LOG="$log" PATH="$bin" "$UPSKILL" "$@"
}

t_constant_processes() {
  local n flow small large
  scaled_repo 3
  scaled_repo 30
  for flow in list no-plugin-list plugin skill; do
    for n in 3 30; do
      rm -rf "D$n"
      : > "$FIX/batches"
      case "$flow" in
        list) counted "count-$flow-$n" "test/scale$n" --list > "list-$n.log" ;;
        no-plugin-list) counted "count-$flow-$n" "test/scale$n" --no-plugin --list > "skills-$n.log" ;;
        plugin) counted "count-$flow-$n" "test/scale$n" --plugin scale --dest "D$n" 2> /dev/null ;;
        skill) counted "count-$flow-$n" "test/scale$n" --skill s2 --dest "D$n" 2> /dev/null ;;
      esac
      [[ "$(wc -l < "$FIX/batches" | tr -d ' ')" -le 2 ]] || fail "$flow on $n skills downloaded in more than two curl batches"
    done
    small=$(wc -l < "count-$flow-3" | tr -d ' ')
    large=$(wc -l < "count-$flow-30" | tr -d ' ')
    [[ "$small" -eq "$large" ]] || fail "$flow: $small processes for 3 skills, $large for 30: $(sort "count-$flow-30" | uniq -c | tr -s ' \n' ' ')"
    [[ "$(grep -c '^curl$' "count-$flow-30")" -le 5 ]] || fail "$flow: more than five curl processes"
  done
  has list-30.log "    s30 (skills/s30/SKILL.md)"
  has skills-30.log "Skill 30 in two lines"
  has skills-30.log "Found 30 skill(s)"
  test -x D30/s2/scripts/run.sh || fail "run.sh lost its mode"
  [[ "$(find D30 -name SKILL.md | wc -l | tr -d ' ')" -eq 1 ]] || fail "--skill installed more than one skill"
}

for mode in api zip; do
  check "spec plugin installs unchanged with a plugin marker" "$mode" t_spec_install
  check "vendor-layout plugin (.grok-plugin, .mcp.json)" "$mode" t_vendor_install
  check "repository with several plugins: --list, --all" "$mode" t_multi
  check "update, outdated, list and info on a plugin" "$mode" t_update_spec
done
check "plugins default to ~/.agents/plugins, nothing else written" api t_spec_default_dest
check "--list shows skills and MCP servers" api t_spec_list
check "repository without a manifest behaves as before" api t_no_manifest
check "--no-plugin installs only skills" api t_no_plugin
check "--skill against a plugin installs that skill" api t_skill_against_plugin
check "--plugin selects plugins by manifest name" api t_multi_select
check "--plugin conflicts with --no-plugin, --skill, --all, --list" api t_flag_conflicts
check "update writes vendor manifests, keeps other dotfiles" api t_update_vendor_dotfiles
check "outdated, update, list, info in ~/.agents/plugins" zip t_default_location_update
check "unmarked plugin folder: skip, or replace with --force" api t_unmarked_and_force
check "invalid manifest names are refused" api t_invalid_names
check "plugin and skill on the same destination folder are refused" api t_collision
check "process count does not grow with the number of skills" api t_constant_processes
check "update keeps repositories with similar names apart" api t_update_cache_key
check "update after a failed download fetches the file again" api t_update_after_failed_download

echo ""
echo "$PASSED passed, ${#FAILED[@]} failed"
if [[ ${#FAILED[@]} -gt 0 ]]; then
  printf '  failed: %s\n' "${FAILED[@]}"
  exit 1
fi
echo 'PLUGIN TESTS PASSED'

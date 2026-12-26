import assert from 'node:assert/strict';
import {readFile, readdir} from 'node:fs/promises';
import {fileURLToPath, pathToFileURL} from 'node:url';
import path from 'node:path';

const root = fileURLToPath(new URL('../', import.meta.url));
const modules = process.env.KERNEL_NODE_MODULES;
assert.ok(modules, 'Run bash tests/test-kernel.sh');
const {createNodeKernel, nodeTransport} = await import(pathToFileURL(path.join(modules, '@ai-ecoverse/slicc-kernel/dist/node.js')));
const source = 'https://raw.githubusercontent.com/ai-ecoverse/gh-upskill/main/';
const scripts = new Map(await Promise.all(['install.sh', 'upskill', 'gh-upskill'].map(async name => [source + name, await readFile(path.join(root, name))])));
const transport = nodeTransport();
const send = transport.fetch.bind(transport);
let counts = {};
let page = false;
transport.fetch = async request => {
  const script = scripts.get(request.url);
  if (!script) {
    const host = new URL(request.url).host;
    counts[host] = (counts[host] || 0) + 1;
    if (page && (host === 'codeload.github.com' || host === 'github.com')) {
      const error = new Error(`${request.url}: refused, as seven's page transport refuses hosts without CORS`);
      error.status = 502;
      throw error;
    }
    return send(request);
  }
  return {
    status: 200,
    statusText: 'OK',
    headers: [['content-type', 'text/plain'], ['content-length', String(script.length)]],
    body: (async function* () { yield script; })(),
    cancel: async () => {},
  };
};
const kernel = await createNodeKernel({network: {transport}, env: {
  HOME: '/home',
  PNPM_HOME: '/home/.local/share/pnpm',
  PATH: '/usr/bin:/bin:/home/.local/share/pnpm/bin',
  ...(process.env.GITHUB_TOKEN ? {GITHUB_TOKEN: process.env.GITHUB_TOKEN} : {}),
  ...(process.env.GH_TOKEN ? {GH_TOKEN: process.env.GH_TOKEN} : {}),
}});
async function copy(directory, destination) {
  for (const entry of await readdir(directory, {withFileTypes: true})) {
    const src = path.join(directory, entry.name);
    const dest = `${destination}/${entry.name}`;
    if (entry.isDirectory()) await copy(src, dest);
    else if (entry.isFile()) await kernel.writeFile(dest, await readFile(src));
  }
}
async function sh(name, script) {
  counts = {};
  const result = await kernel.run(['bash', '-e', '-o', 'pipefail', '-c', script], {cwd: '/home'});
  process.stdout.write(result.stdout);
  process.stderr.write(result.stderr);
  console.log(`${name}: ${JSON.stringify(counts)}`);
  assert.equal(result.status, 0, `${name} must succeed in the SLICC kernel`);
  return counts;
}
try {
  await copy(path.join(modules, '@ai-ecoverse'), '/node_modules/@ai-ecoverse');
  const installs = await sh('installs', `
    uname -a
    uname -sm | grep -E "Emscripten|wasm32"
    echo "$PATH"
    for tool in git gh unzip python perl; do
      if command -v "$tool"; then exit 1; fi
    done
    command -v tar
    command -v gzip
    curl -fsSL ${source}install.sh | bash
    test "$(command -v upskill)" = "$PNPM_HOME/bin/upskill"
    export SLICC_PAGE_LOOPBACK=1
    curl -fsSL ${source}install.sh | bash
    test "$(command -v upskill)" = "$PNPM_HOME/bin/upskill"
    unset SLICC_PAGE_LOOPBACK
    upskill adobe/helix-website --skill "Searching AEM Documentation"
    test -f "$HOME/.pi/agent/skills/docs-search/SKILL.md"
    upskill read docs-search > /home/read-back.md
    cp "$HOME/.pi/agent/skills/docs-search/SKILL.md" /home/installed-skill.md
    test -s "$HOME/.pi/agent/skills/docs-search/scripts/search.js"
    upskill adobe/helix-website --path .claude/skills/docs-search --skill "Searching AEM Documentation" --dest /home/explicit
    test -f /home/explicit/docs-search/SKILL.md
    jq -e '.kind == "github" and .source == "adobe/helix-website" and (.sha | test("^[0-9a-f]{40}$")) and (.files | index("SKILL.md"))' "$HOME/.pi/agent/skills/docs-search/.upskill"
    upskill list > /home/list.log
    grep -q 'adobe/helix-website@' /home/list.log
    S=/home/system-skills
    old=1fd7a319946c495c6ed95c79a43143fabf0fe0e4
    upskill ai-ecoverse/skills -b "$old" --path skills/slack --all --dest "$S"
    jq -e --arg old "$old" '.sha == $old and .ref == $old and .path == "skills/slack"' "$S/slack/.upskill"
    test -f "$S/slack/scripts/slack-support.jsh"
    P=/home/plugins
    aa=fcf4dcb5a02b58e4e1fb14ffb7f18862a5f0c0c0
    upskill adobe/skills -b "$aa" --path plugins/adobe-analytics --all --dest "$P"
    test -f "$P/adobe-analytics/plugin.json"
    test -f "$P/adobe-analytics/mcp.json"
    test -f "$P/adobe-analytics/.mcp.json"
    test -f "$P/adobe-analytics/.claude-plugin/plugin.json"
    test -f "$P/adobe-analytics/skills/aa-kpi-pulse/SKILL.md"
    test ! -e "$P/aa-kpi-pulse"
    jq -e --arg aa "$aa" '.kind == "github" and .type == "plugin" and .plugin == "adobe-analytics" and .path == "plugins/adobe-analytics" and .sha == $aa and (.files | index(".mcp.json"))' "$P/adobe-analytics/.upskill"
  `);
  assert.equal(installs['api.github.com'] ?? 0, 0, 'installs with tar and gzip use no GitHub API request');
  await kernel.writeFile('/home/test-no-awk.sh', await readFile(path.join(root, 'tests/test-no-awk.sh')));
  await sh('no awk', 'UPSKILL="$(command -v upskill)" bash /home/test-no-awk.sh');
  await sh('updates', `
    S=/home/system-skills
    old=1fd7a319946c495c6ed95c79a43143fabf0fe0e4
    jq -c '{kind, source, skill, path, sha, version, installed, files}' "$S/slack/.upskill" > /home/slicc6-marker
    cp /home/slicc6-marker "$S/slack/.upskill"
    echo '{"ts":"1"}' > "$S/slack/.last-post-C1.json"
    echo '{"w":1}' > "$S/slack/.watch-C1.json"
    echo '{"e":1}' > "$S/slack/emoji-cache.json"
    upskill info slack --dest "$S" > /home/info.log
    grep -q 'Commit: 1fd7a31' /home/info.log
    upskill outdated --dest "$S" > /home/outdated.log
    grep -q '^  slack  *1fd7a31' /home/outdated.log
    upskill update slack --dest "$S"
    test ! -e "$S/slack/scripts/slack-support.jsh"
    test -f "$S/slack/scripts/slack-support"
    grep -q '"ts":"1"' "$S/slack/.last-post-C1.json"
    test -f "$S/slack/.watch-C1.json"
    test -f "$S/slack/emoji-cache.json"
    jq -e --arg old "$old" '.sha != $old and (.sha | test("^[0-9a-f]{40}$")) and (.files | index("scripts/slack-support.jsh") | not)' "$S/slack/.upskill"
    upskill outdated --dest "$S" > /home/outdated-after.log
    grep -q 'up to date' /home/outdated-after.log
    P=/home/plugins
    upskill update adobe-analytics --dest "$P" 2> /home/plugin-update.log
    grep -q 'adobe-analytics is up to date' /home/plugin-update.log
    upskill list --dest "$P" > /home/plugin-installed.log
    grep -q 'adobe/skills@fcf4dcb' /home/plugin-installed.log
    upskill info adobe-analytics --dest "$P" > /home/plugin-info.log
    grep -q 'Plugin: adobe-analytics' /home/plugin-info.log
    grep -q 'adobe-analytics  https://aa-mcp.adobe.io/mcp (streamable-http)' /home/plugin-info.log
    grep -q 'aa-kpi-pulse (skills/aa-kpi-pulse/SKILL.md)' /home/plugin-info.log
  `);
  page = true;
  const pageInstall = await sh('page transport', `
    upskill adobe/helix-website --skill "Searching AEM Documentation" --dest /home/page 2> /home/page.log
    test "$(cksum < /home/page/docs-search/SKILL.md)" = "$(cksum < "$HOME/.pi/agent/skills/docs-search/SKILL.md")"
    test -s /home/page/docs-search/scripts/search.js
    if grep -q -e Error -e Warning -e 502 /home/page.log; then cat /home/page.log; exit 1; fi
  `);
  assert.equal(pageInstall['api.github.com'], 2, 'the page transport lists the repository with two GitHub API requests');
  assert.equal(pageInstall['codeload.github.com'], 1, 'the page transport tries codeload once');
  assert.ok(pageInstall['raw.githubusercontent.com'] > 0, 'the page transport reads files from raw.githubusercontent.com');
  const manifest = await kernel.readFile('/home/installed-skill.md');
  assert.match(new TextDecoder().decode(manifest), /name: Searching AEM Documentation/);
  assert.deepEqual(await kernel.readFile('/home/read-back.md'), manifest);
  console.log('KERNEL TEST PASSED');
} finally {
  kernel.terminate();
}

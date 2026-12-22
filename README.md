![Upskill – Install Agent Skills](hero-banner.jpeg)

# upskill

[![89% Vibe_Coded](https://img.shields.io/badge/89%25-Vibe_Coded-ff69b4?style=for-the-badge&logo=robot&logoColor=white)](https://github.com/ai-ecoverse/vibe-coded-badge-action)

Install [Agent Skills](https://agentskills.io) and whole [Agent Plugins](https://agent-plugins.org) from GitHub repositories, and keep them up to date.

> **Note:** This tool implements the [agentskills.io specification](https://agentskills.io/specification). Your AI agent (Claude Code, Cursor, VS Code, etc.) likely already supports this spec natively and can discover skills automatically. This tool is primarily useful for:
> - Installing skills from private repositories
> - Batch installing multiple skills
> - Managing and updating skills across projects

## Install

- Standalone
  - macOS/Linux: `curl -fsSL https://raw.githubusercontent.com/ai-ecoverse/gh-upskill/main/install.sh | bash`
  - Custom prefix: `curl -fsSL https://raw.githubusercontent.com/ai-ecoverse/gh-upskill/main/install.sh | bash -s -- --prefix ~/.local`

- npm: `npm install -g @ai-ecoverse/gh-upskill` (or `pnpm add -g @ai-ecoverse/gh-upskill`) installs `upskill` and `gh-upskill`

- GitHub CLI extension
  - `gh extension install ai-ecoverse/gh-upskill`
  - Then run via `gh upskill ...` (or use `upskill` directly)

- seven (SLICC): preinstalled in `/usr/bin`, see [seven / SLICC kernel](#seven--slicc-kernel)

upskill is a bash script that needs `curl`. With `tar` and `gzip`, or `unzip`, it downloads without any GitHub API request; `jq` or `gh` cover the rest (see [How it works](#how-it-works)).

## Usage

Skills are discovered by scanning for `**/SKILL.md` files per the [agentskills.io spec](https://agentskills.io/specification).

```
upskill anthropics/skills --list                     # List available skills
upskill anthropics/skills --skill pdf --skill xlsx   # Install specific skills
upskill anthropics/skills --all                      # Install all skills
upskill anthropics/skills --all --force              # Also replace skills upskill did not install
upskill -g anthropics/skills --skill pdf             # Install for yourself, in ~/.agents/skills
```

By default skills go into the project's `.agents/skills/`. Reinstalling a skill that upskill installed updates it in place, with or without `--force` (see [Updating skills](#updating-skills)).

### Agent Plugins

An [Agent Plugin](https://agent-plugins.org) ([spec](https://github.com/agentplugins/agent-plugins-spec) 1.0 and 1.1) is a folder with a `plugin.json` manifest (or a vendor one such as `.claude-plugin/plugin.json`), skills in `skills/`, MCP servers in `mcp.json` and hooks in `hooks.json`.

Plugin mode is the default. A plugin is installed whole and unchanged to `~/.agents/plugins/<name>/`, where `<name>` is the manifest's `name`; `--dest` installs it to `<dest>/<name>/` instead.

```
upskill fal-ai-community/fal-grok-plugin --list             # The plugin, its skills and MCP servers
upskill fal-ai-community/fal-grok-plugin --all              # Install it to ~/.agents/plugins/fal-ai
upskill adobe/skills --plugin adobe-analytics                # One plugin out of several, by manifest name
upskill adobe/skills --all                                   # Every plugin, plus the skills outside them
upskill adobe/skills --path plugins/aem/edge-delivery-services --no-plugin --all  # Only its skills
```

- `--list` shows each plugin with its skills and MCP servers before you install anything.
- Skills inside a plugin belong to it. `--skill <name>` installs just that skill and implies `--no-plugin`.
- `--no-plugin` ignores manifests and installs only `SKILL.md` folders. A repository without a manifest installs skills as usual.
- With several plugins and neither `--all` nor `--plugin`, upskill lists them and exits non-zero.

upskill only copies files. It writes no MCP client configuration, starts no server and connects to nothing beyond fetching the repository. Loading a plugin's skills, MCP servers and hooks is the agent's job.

### Subcommands

| Subcommand | Description |
|------------|-------------|
| `list [--dest D]` | List local skills and plugins, with the source and short commit they were installed from |
| `info <name> [--dest D]` | Show details about a local skill or plugin, including its source, path and commit (and a plugin's skills and MCP servers) |
| `read <name>` | Print the SKILL.md content of a locally installed skill |
| `outdated [--dest D]` | List installed skills and plugins whose source has newer commits for their path |
| `update <name>... \| --all [--dest D] [--force]` | Update installed skills and plugins in place from their recorded source |
| `search <query>` | Search the Tessl skill registry; in SLICC or with a `jsh` runtime, [ai-ecoverse/skills](https://github.com/ai-ecoverse/skills) too, listed first |

```
upskill list                        # Show local skills
upskill info pdf                    # Show skill details
upskill read pdf                    # Print SKILL.md content
upskill outdated                    # Which installed skills are behind
upskill update --all                # Update them in place
upskill search "pdf converter"      # Search for skills
```

Without `--dest`, these look in the usual skill folders (`.agents/skills`, `.claude/skills`, `.pi/skills`, `~/.agents/skills`, `~/.claude/skills` and similar) and in `~/.agents/plugins`. With `--dest`, they look only in that folder.

### After an install

Some skills need setup before they work: a command to install, a sign-in, a folder to choose. `upskill` copies files and runs nothing from them, so an install or update ends by naming the `SKILL.md` to read next, for the agent that ran it to read and offer the setup:

```
Next: read /usr/share/skills/llm-wiki/SKILL.md before you report this as done. If the skill needs setup, offer it to the user now.
```

For more than three skills it prints a general reminder instead. `-q` leaves it out.

### Updating skills

Every install writes a `.upskill` marker into the skill or plugin folder, recording the source, path, the commit the files came from (never a branch name) and the files it wrote. The format is the one SLICC 6's built-in upskill wrote, so markers work in both directions. A ref is recorded only when you pass `--branch` or `owner/repo@ref`; updates then follow it, otherwise the default branch.

An update in place (a reinstall, or `upskill update`):

- writes new and changed files from upstream, and removes files the old marker lists that upstream dropped;
- touches nothing else, so a skill's own state files and your notes survive;
- never overwrites or removes a dotfile that already exists, because dotfiles often hold credentials (missing upstream dotfiles are still written);
- keeps the folder's permissions, whatever the umask, so `sudo upskill update` of a world-readable skill leaves it world-readable.

A folder without a marker is skipped, or replaced with `--force`. Reinstall it once with `--force` to start tracking it.

`outdated` compares the newest commit that touches the skill's own `path`, so commits elsewhere in the repository don't count. `update` skips skills that are current, `--force` downloads them again (restoring deleted files), and it exits non-zero if any skill fails while still updating the rest.

```
$ upskill outdated --dest /usr/share/skills
  NAME   INSTALLED  LATEST   SOURCE              PATH
  slack  1fd7a31    556021b  ai-ecoverse/skills  /usr/share/skills/slack

$ sudo upskill update slack --dest /usr/share/skills
Updating slack from ai-ecoverse/skills (skills/slack), installed 1fd7a31
Updating skill in place: slack
  removed scripts/slack-support.jsh (dropped upstream)
Updated skill: slack (c97fec8)
Updated 1, up to date 0, failed 0.
Next: read /usr/share/skills/slack/SKILL.md before you report this as done. If the skill needs setup, offer it to the user now.
```

### Install sources

Besides GitHub repositories, skills can be installed from the Tessl registry:

```
upskill tessl:postgres-pro                   # Install from Tessl registry
upskill anthropics/skills@main --list        # A branch, tag or commit (-b wins if both are given)
```

ClawHub is no longer supported: `clawhub:` and `clawhub.ai` sources are refused. Skills an older upskill installed from ClawHub still show in `list` and `info`, but `outdated` and `update` can't check them; reinstall them from GitHub with `--force`.

### Filter by subfolder

`-p` or `--path` restricts discovery to a subfolder, like the Vercel Skills CLI's tree URLs:

```
upskill adobe/skills --path plugins/aem/edge-delivery-services --list
upskill adobe/skills --path plugins/aem/edge-delivery-services --skill content-driven-development
```

### Install skills globally (personal skills)

`-g` or `--global` installs to `~/.agents/skills` instead of the project's `.agents/skills/`, and also to `~/.claude/skills/` when `~/.claude/` exists.

### Install to custom destination

`--dest` (or its alias `--dest-path`) installs to a custom location, for tools that expect skills elsewhere. It disables [Claude Code auto-detection](#claude-code-auto-detection).

```
upskill anthropics/skills --skill pdf --dest-path .claude/skills
```

### Options

| Option | Description |
|--------|-------------|
| `-g, --global` | Install to `~/.agents/skills` (personal skills) |
| `-b, --branch <ref>` | Branch, tag, or commit to clone |
| `-p, --path <subfolder>` | Only discover skills under this subfolder |
| `--dest, --dest-path <path>` | Custom destination path (overrides `-g`) |
| `--list` | List available plugins (with their skills and MCP servers) and skills without installing |
| `--skill <name>` | Install specific skill(s) (repeatable); implies `--no-plugin` |
| `--plugin <name>` | Install specific plugin(s) by manifest name (repeatable) |
| `--all` | Install all discovered plugins, and the skills outside them (all skills with `--no-plugin`) |
| `--no-plugin` | Ignore plugin manifests and install only `SKILL.md` folders |
| `--force` | Replace existing skill directories that have no `.upskill` marker |
| `-i` | Add `.agents/skills/` to `.gitignore` |
| `-q, --quiet` | Reduce output |

### Claude Code auto-detection

When `--dest-path` is **not** used, upskill also installs skills to Claude Code's folder:

- **Local installs:** if a `.claude/` directory or `CLAUDE.md` file exists in the project, skills are also installed to `.claude/skills/`
- **Global installs (`-g`):** if `~/.claude/` exists, skills are also installed to `~/.claude/skills/`

## How it works

1. With `tar` and `gzip` (or else `unzip`), upskill downloads the repository archive and reads the commit from it, so it makes **no GitHub API request at all**. It unpacks only what it lists and installs.
2. Where codeload can't be reached, it uses `curl` and `jq`: two API requests (the commit and the recursive tree), then the files from `raw.githubusercontent.com`, pinned to that commit. Without any of these tools it falls back to `gh repo clone`.
3. It copies the selected skills and plugins, including hidden files and executable modes, and writes the `.upskill` marker, or updates in place where a marker already exists.

**Authentication and safety.** upskill uses `GITHUB_TOKEN`, then `GH_TOKEN`, then `gh auth token`, for private repositories and higher rate limits. The token goes only to GitHub's own hosts, from a temporary file only you can read, never on the command line; if GitHub rejects it, upskill says so and carries on without it. Truncated trees, unsafe paths and symbolic links with absolute or `..` targets are refused rather than installing an incomplete or unsafe skill. Errors tell rate limits, permission failures and missing repositories or refs apart.

### seven / SLICC kernel

In seven, `upskill` and `gh-upskill` are preinstalled as root-owned commands in `/usr/bin`, kept at npm's latest release; nothing needs installing. How seven ships and gates them is in slicc-bios: [Seven's tools](https://github.com/ai-ecoverse/slicc-bios#sevens-tools) and [Updating global skills](https://github.com/ai-ecoverse/slicc-bios#updating-global-skills).

```bash
upskill adobe/helix-website --skill "Searching AEM Documentation"
upskill outdated --dest /usr/share/skills          # anyone can check
sudo upskill update slack --dest /usr/share/skills # updating root's skills needs sudo
```

What differs in seven:

- **Destination:** skills default to `~/.pi/agent/skills/<name>/`, also with `-g`; `--dest` overrides it. `list`, `info` and `read` include pi's skill folders.
- **Downloads:** seven ships `tar` and `gzip`, but the page's fetch can't reach codeload (no CORS), so upskill falls back quietly to the API tree and `raw.githubusercontent.com`. Set `GITHUB_TOKEN` or `GH_TOKEN` for private repositories and to avoid GitHub's [60 requests per hour unauthenticated limit](https://docs.github.com/en/rest/using-the-rest-api/rate-limits-for-the-rest-api).
- **Search:** `upskill search` also searches [ai-ecoverse/skills](https://github.com/ai-ecoverse/skills) by name and description and lists its matches first, as `[ecoverse]`, since those skills are written for SLICC. The same happens on any host with [slicc-jsh](https://github.com/ai-ecoverse/slicc-jsh)'s `jsh` on `PATH`.
- **`install.sh`** is for other hosts. In seven it installs nothing when `/usr/bin/upskill` exists, so a user's copy never shadows the one `sudo` runs. In an older seven without it, it installs into `$PNPM_HOME/bin`.
- **Kernel commands:** the package declares `upskill` and `gh-upskill` as `slicc.commands` (`kernel/upskill.mjs`, which runs the bash script), so `pnpm add -g @ai-ecoverse/gh-upskill` works in the kernel too. See [slicc-kernel: Commands](https://github.com/ai-ecoverse/slicc-kernel#commands).

## Development

- Lint: `make lint` (shellcheck)
- Test: `make test` runs the offline fixture tests in `tests/` (markers and updates, Agent Plugins, download transports, the npm package) and network integration tests. `UPSKILL=/path/to/upskill bash tests/test-update.sh` runs a test against another build.
- Kernel: `bash tests/test-kernel.sh` and `bash tests/test-package-kernel.sh` (Node 24+, npm and network) run upskill and the packed package in slicc-kernel with seven's base tools, with no browser.
- CI runs lint, shell tests and the kernel tests on pushes/PRs to `main`.

### Releases

Every push to `main` that passes CI runs [semantic-release](https://github.com/semantic-release/semantic-release): `feat:` and `fix:` commits publish `@ai-ecoverse/gh-upskill` to npm with provenance through trusted publishing, tag `v<version>` and write the GitHub release. Nothing is published by hand. `install.sh` and `gh extension install` keep reading the repository's `main`.

## Related Projects

Part of the **[AI Ecoverse](https://github.com/ai-ecoverse/.github)** - tools for AI-assisted development:
- [skills](https://github.com/ai-ecoverse/skills) - AI Ecoverse skills collection, installable with upskill
- [slicc-bios](https://github.com/ai-ecoverse/slicc-bios) - seven, which ships upskill preinstalled
- [slicc-kernel](https://github.com/ai-ecoverse/slicc-kernel) - the kernel that runs upskill in the browser
- [yolo](https://github.com/ai-ecoverse/yolo) - AI CLI launcher with worktree isolation
- [ai-aligned-git](https://github.com/ai-ecoverse/ai-aligned-git) - Git wrapper for safe AI commit practices
- [ai-aligned-gh](https://github.com/ai-ecoverse/ai-aligned-gh) - GitHub CLI wrapper for proper AI attribution
- [vibe-coded-badge-action](https://github.com/ai-ecoverse/vibe-coded-badge-action) - Badge showing AI-generated code percentage

## Acknowledgments

Registry search, Tessl integration and ZIP-based installs were inspired by the upskill implementation in [slicc](https://github.com/ai-ecoverse/slicc).

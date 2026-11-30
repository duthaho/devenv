# 60-ai — Claude Code and Codex

Installs both CLIs on macOS, Linux, WSL2 and Windows. This module always runs
with `devenv up`, including `--non-interactive`; it is absent from the optional
menu. Node >=22.20, npm and git must be available from `30-toolchains` (keep
Node selected when configuring language toolchains). Missing prerequisites or
failed installs fail the module instead of recording a successful install.
Login remains a manual user action. Bootstrap never logs in or writes tokens.

## Manifests

- `config/tool-versions.txt`: AI CLIs and their runtime tools' npm version policy.
  `latest` preserves the existing version policy; exact versions are supported.
  Existing CLI versions are preserved, with `WARN` on pinned version drift;
  newly installed versions are verified before proceeding.
- `config/ai/manifest.json`: two marketplaces, seven Claude plugins, one
  standalone skill and the pinned `skills` installer version. Third-party Git
  sources use full commit SHAs. Claude's reserved `claude-plugins-official`
  marketplace rejects commit SHAs and requires a branch/tag, so it follows `main`.
- `config/claude/mcp-servers.json`: keyless HTTP MCP servers for both agents.
  **context7 is enabled by default** at `https://mcp.context7.com/mcp` for
  version-specific library documentation. Remove its entry to opt out of future
  installs. Removing a manifest entry never uninstalls existing user settings.

The seven plugins are `security-guidance`, `pyright-lsp`, `typescript-lsp`,
`commit-commands`, `frontend-design` (claude-plugins-official), and
`coding-loop`, `research` (skillhub). The only standalone skill is
`agent-browser`, installed for Claude and Codex. The manifest does not include
personal productivity packs, duplicate review/design skills or video workflows.
Existing installations outside this approved set are preserved, never pruned.

The same module installs `pyright`, `typescript-language-server`, its required
`typescript@6` runtime (`tsc`), and the `agent-browser` CLI from npm. Their exact
versions are recorded in `config/tool-versions.txt` and verified after installation.
Doctor checks each binary independently.

Browser installation follows [the official agent-browser instructions](https://agent-browser.dev/installation).
An existing managed or system Chrome/Chromium is reused. Otherwise, run
`agent-browser install` on macOS/Windows, or `agent-browser install --with-deps`
on apt/dnf/yum Linux to include system libraries. Arch uses the official
`pacman -S --needed --noconfirm chromium` package because upstream's dependency
installer does not support pacman. Package installation on Linux may require
sudo. A custom `AGENT_BROWSER_EXECUTABLE_PATH` is preserved; an invalid path is
reported instead of silently installing another browser.

Doctor checks browser files without launching Chrome or running upstream
`agent-browser doctor`, which auto-cleans daemon files. CI separately launches
an isolated `about:blank` session and closes it, on all three OSes. Existing
browser installations prevent repeat downloads and package-manager calls.

## Installation and repeat runs

Bash and PowerShell entrypoints call the same dependency-free Node reconciler,
`manage.cjs`. Plugin registration uses `claude plugin marketplace add repo#sha`
and `claude plugin install name@marketplace --scope user`; no manual cache clones.
Existing marketplace refs and disabled-plugin choices are preserved and reported
as warnings. A marketplace name bound to another repository fails explicitly.
There is no plugin update, enable, uninstall or prune operation.

Standalone skills use `npx --yes skills@1.9.1 add owner/repo@sha --global
--agent claude-code codex --skill ... --yes`. The installer owns
`~/.agents/.skill-lock.json` (or `$XDG_STATE_HOME/skills/.skill-lock.json`).
Matching locks and links are reused; missing agent links are repaired. A name
belonging to another source, or an unmanaged existing skill, stops installation
with a collision error. Move/rename that skill yourself before retrying.

[OpenAI's official skill documentation](https://developers.openai.com/codex/skills/)
specifies **`~/.agents/skills`** as Codex's user directory and supports symlinked
folders. We do not install to the legacy `~/.codex/skills` location.
Claude plugin skill directories, including manifest-declared paths outside
`skills/`, are linked into Codex through adapters under
`~/.cache/devenv/codex-plugin-skills`. Adapters rewrite only the frontmatter
`name` to `<plugin>-<marketplace>-<skill>` so equal upstream names remain distinct.
References and scripts link to the installed plugin's assets; Windows uses
directory junctions and copies individual asset files. Plugin originals are
unchanged. Managed adapters can be replaced; unmanaged destinations cannot.

Commands, agents, hooks, LSP, bundled MCP and Claude runtime variables are not
translated. Doctor reports these components as `SKIP`; a linked skill that needs
Claude-specific runtime features may still require adaptation before use in Codex.

context7 is added at Claude user scope and by appending a missing server table
to `~/.codex/config.toml` (`$CODEX_HOME/config.toml` when configured), as supported
by [Codex's MCP configuration documentation](https://developers.openai.com/codex/mcp/).
We avoid `codex mcp add --url` because it can initiate an interactive OAuth flow.
Existing config bytes, comments and other servers remain unchanged. An inline
`mcp_servers = {...}` table requires manual addition instead of being rewritten.
Existing MCP settings are preserved; differing URLs produce `WARN`.
No API key or secret is required. Context7's unauthenticated service limits apply.

The module reconciles even when its `.done` marker matches, so changes to these
manifests or removal of tools/links take effect without `--force`. A second run
with matching state performs no install/add and does not rewrite adapters.
`--only 60-claude` and `--only 65-ai-cli` (PowerShell `-Only`) alias to `60-ai`
for one release; the same aliases work for skip/from selectors. Old module
markers cannot suppress the new module.

## Checks and controls

`devenv doctor` reports each CLI, marketplace/plugin, standalone skill on each
agent, plugin skill in Codex, and MCP entry. Missing required components are
`FAIL` (nonzero exit); preserved version/config differences are `WARN`.
Doctor never installs, launches browsers, cleans daemon state or modifies settings.

```sh
node modules/60-ai/manage.cjs plan   # read-only declared install plan
bash modules/60-ai/doctor.sh
node --test tests/ai-manager.test.cjs
```

Environment variables (no new secrets):

| Variable | Effect |
| --- | --- |
| `DEVENV_SKIP_NPM_INSTALL=1` | Offline CI: skip all AI installation/configuration |
| `DEVENV_SKIP_CLAUDE_INSTALL=1` | Skip Claude npm install and plugin registration/sync |
| `DEVENV_SKIP_CODEX_INSTALL=1` | Skip Codex npm install |
| `DEVENV_SKIP_AGENT_BROWSER_INSTALL=1` | Skip agent-browser CLI and browser installation (skill still installs) |
| `DEVENV_SKIP_BROWSER_INSTALL=1` | Skip browser download/system packages while retaining CLI installation |
| `DEVENV_TOOL_VERSIONS_FILE` | Override the CLI version manifest |
| `DEVENV_CACHE_DIR` | Existing devenv cache override, including plugin adapters |
| `CLAUDE_CONFIG_DIR` | Claude's configured user directory |
| `CODEX_HOME` | Honored by the Codex CLI for MCP configuration |
| `XDG_STATE_HOME` | Honored by skills CLI for the global lock |
| `AGENT_BROWSER_EXECUTABLE_PATH` | Existing custom browser override, checked without modification |

`DEVENV_AI_CLI_ENABLED`, `DEVENV_CLAUDE_PLUGIN_FILE` and the old clone-cache
override are retired. For rollback, revert the PR and restore backed-up user
configuration if needed. Reverting repository code does not uninstall packages,
remove plugins/skills or undo MCP registrations; remove those manually only
after reviewing your user configuration. Third-party pins need security review
before merge.

CLI-specific skip flags do not disable the standalone skill installation for
either agent, or MCP configuration for an already-installed agent. Use
`DEVENV_SKIP_NPM_INSTALL=1` for a completely offline AI bootstrap. Doctor ignores
installation skip flags and reports the actual missing components.

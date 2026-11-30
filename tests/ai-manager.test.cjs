'use strict';
const { test } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const os = require('node:os');
const { createManager, command } = require('../modules/60-ai/manage.cjs');
const root = path.resolve(__dirname, '..');
const sha = 'a'.repeat(40);
const write = (file, data) => { fs.mkdirSync(path.dirname(file), { recursive: true }); fs.writeFileSync(file, data); };
const json = (file, value) => write(file, JSON.stringify(value));
function fixture(t, overrides = {}) {
  const user = fs.mkdtempSync(path.join(os.tmpdir(), 'devenv-ai-'));
  t.after(() => fs.rmSync(user, { recursive: true, force: true }));
  const manifest = { skillsCliVersion: '1.9.1', marketplaces: [{ name: 'example', repo: 'org/plugins', ref: sha, plugins: ['review'] }],
    skills: [{ repo: 'org/skills', ref: sha, names: ['standalone'] }] };
  const state = { cli: {}, markets: [], plugins: [], mcp: {}, calls: [], output: [], ...overrides };
  const pluginRoot = path.join(user, 'plugin');
  write(path.join(pluginRoot, 'skills/research/SKILL.md'), '---\nname: research\ndescription: research\n---\nRead references/context.md\n');
  write(path.join(pluginRoot, 'skills/research/references/context.md'), 'preserve relative assets');
  function run(tool, args, optional = false) {
    state.calls.push([tool, ...args]);
    if (args[0] === '--version') {
      if (state.cli[tool]) return `${tool} ${state.cli[tool]}`;
      if (optional) return null;
      throw new Error(`${tool} missing`);
    }
    if (tool === 'npm') {
      const pkg = args[2].replace(/@\d.*$/, '');
      const executable = { '@anthropic-ai/claude-code': 'claude', '@openai/codex': 'codex', typescript: 'tsc' }[pkg] || pkg;
      state.cli[executable] = state.installVersion || args[2].match(/@(\d+\.\d+\.\d+)$/)?.[1] || '1.2.3'; return '';
    }
    if (tool === 'agent-browser' && args[0] === 'install') {
      const platform = overrides.options?.platform || process.platform;
      const relative = platform === 'win32' ? 'chrome.exe' : platform === 'darwin'
        ? 'Google Chrome for Testing.app/Contents/MacOS/Google Chrome for Testing' : 'chrome';
      write(path.join(user, '.agent-browser/browsers/chrome-test', relative), 'browser fixture');
      return '';
    }
    if (tool === 'npx') {
      const end = args.indexOf('--yes', 1);
      const names = args.slice(args.indexOf('--skill') + 1, end);
      const lockPath = path.join(user, '.agents/.skill-lock.json');
      const lock = fs.existsSync(lockPath) ? JSON.parse(fs.readFileSync(lockPath)) : { skills: {} };
      for (const name of names) {
        for (const dir of ['.agents', '.claude']) write(path.join(user, dir, 'skills', name, 'SKILL.md'), `---\nname: ${name}\ndescription: test\n---\n`);
        lock.skills[name] = { source: 'org/skills', ref: sha, commit: sha };
      }
      json(lockPath, lock); return '';
    }
    if (args.slice(0, 3).join(' ') === 'plugin marketplace add') {
      state.markets.push({ name: 'example', repo: 'org/plugins', ref: sha }); return '';
    }
    if (args.slice(0, 2).join(' ') === 'plugin install') {
      state.plugins.push({ id: args[2], scope: 'user', enabled: true, installPath: pluginRoot }); return '';
    }
    if (args.slice(0, 2).join(' ') === 'mcp get') {
      const existing = state.mcp[`${tool}/${args[2]}`];
      if (existing !== undefined) return existing;
      const config = path.join(overrides.options?.env?.CODEX_HOME || path.join(user, '.codex'), 'config.toml');
      if (tool === 'codex' && fs.existsSync(config) && fs.readFileSync(config, 'utf8').includes('[mcp_servers."context7"]')) return fs.readFileSync(config, 'utf8');
      return null;
    }
    if (args.slice(0, 2).join(' ') === 'mcp add') {
      state.mcp[`${tool}/context7`] = 'https://mcp.context7.com/mcp'; return '';
    }
    throw new Error(`Unexpected command ${tool} ${args.join(' ')}`);
  }
  const manager = createManager({ user, manifest, env: {}, run, json: (_, args) => args[1] === 'marketplace' ? state.markets : state.plugins,
    mcp: [{ name: 'context7', json: { type: 'http', url: 'https://mcp.context7.com/mcp' } }], output: line => state.output.push(line), ...overrides.options });
  return { user, manager, state, pluginRoot, manifest, run };
}
test('manifest matches the approved two marketplaces, seven plugins and agent-browser skill', () => {
  const manifest = JSON.parse(fs.readFileSync(path.join(root, 'config/ai/manifest.json')));
  assert.deepEqual(manifest.marketplaces.map(m => m.name), ['claude-plugins-official', 'skillhub']);
  assert.deepEqual(manifest.marketplaces.flatMap(m => m.plugins), ['security-guidance', 'pyright-lsp', 'typescript-lsp', 'commit-commands', 'frontend-design', 'coding-loop', 'research']);
  assert.deepEqual(manifest.skills.map(s => ({ repo: s.repo, names: s.names })), [{ repo: 'vercel-labs/agent-browser', names: ['agent-browser'] }]);
  for (const source of [...manifest.marketplaces.filter(m => m.name !== 'claude-plugins-official'), ...manifest.skills]) assert.match(source.ref, /^[a-f0-9]{40}$/);
  assert.equal(manifest.marketplaces.find(m => m.name === 'claude-plugins-official').ref, 'main');
  assert.deepEqual(manifest.tools.map(tool => tool.command), ['pyright', 'tsc', 'typescript-language-server', 'agent-browser']);
});
test('fresh install installs BOTH CLIs without an opt-in and verifies versions', t => {
  const { manager, state } = fixture(t);
  assert.equal(manager.execute(true), 0);
  assert.equal(state.calls.filter(c => c[0] === 'npm').length, 2);
  assert.deepEqual(Object.keys(state.cli).sort(), ['claude', 'codex']);
  assert.ok(state.calls.some(c => c.join(' ').includes('marketplace add org/plugins#' + sha)));
  assert.ok(state.calls.some(c => c.join(' ') === 'claude plugin install review@example --scope user'));
});
test('second reconciliation changes no state and makes no install/add calls', t => {
  const { manager, state, user } = fixture(t);
  assert.equal(manager.execute(true), 0);
  const target = path.join(user, '.agents/skills/review-example-research/SKILL.md');
  const mtime = fs.statSync(target).mtimeMs;
  state.calls.length = 0;
  assert.equal(manager.execute(true), 0);
  assert.equal(fs.statSync(target).mtimeMs, mtime);
  assert.ok(state.calls.every(call => !call.includes('install') && !call.includes('add')));
});
test('skills command is pinned, global, noninteractive and targets both agents', t => {
  const { manager, state } = fixture(t);
  manager.standalone(true);
  assert.deepEqual(state.calls[0], ['npx', '--yes', 'skills@1.9.1', 'add', `org/skills@${sha}`, '--global', '--agent', 'claude-code', 'codex', '--skill', 'standalone', '--yes']);
  assert.ok(state.output.includes('PASS claude skill standalone'));
  assert.ok(state.output.includes('PASS codex skill standalone'));
});
test('a missing agent link is repaired even when the source lock is present', t => {
  const { manager, user, state } = fixture(t);
  manager.standalone(true);
  fs.rmSync(path.join(user, '.claude/skills/standalone'), { recursive: true });
  state.calls.length = 0;
  manager.standalone(true);
  assert.equal(state.calls.filter(c => c[0] === 'npx').length, 1);
});
test('unmanaged skill name collisions fail without overwriting', t => {
  const { manager, user, state } = fixture(t);
  const file = path.join(user, '.agents/skills/standalone/SKILL.md');
  write(file, 'mine');
  assert.throws(() => manager.standalone(true), /collision/);
  assert.equal(fs.readFileSync(file, 'utf8'), 'mine');
  assert.equal(state.calls.length, 0);
});
test('locked skill from a different repository is preserved', t => {
  const { manager, user } = fixture(t);
  json(path.join(user, '.agents/.skill-lock.json'), { skills: { standalone: { source: 'other/repo' } } });
  assert.throws(() => manager.standalone(true), /collision/);
});
test('namespaced plugin links have distinct frontmatter and readable assets', t => {
  const { manager, user, pluginRoot } = fixture(t);
  manager.syncSkills('review@example', pluginRoot, {}, true);
  manager.syncSkills('review@another', pluginRoot, {}, true);
  for (const market of ['example', 'another']) {
    const folder = path.join(user, `.agents/skills/review-${market}-research`);
    assert.ok(fs.lstatSync(folder).isSymbolicLink());
    assert.match(fs.readFileSync(path.join(folder, 'SKILL.md'), 'utf8'), new RegExp(`name: review-${market}-research`));
    assert.equal(fs.readFileSync(path.join(folder, 'references/context.md'), 'utf8'), 'preserve relative assets');
  }
  assert.match(fs.readFileSync(path.join(pluginRoot, 'skills/research/SKILL.md'), 'utf8'), /name: research/);
});
test('plugin skills declared outside skills/ and nested skill packs are discovered', t => {
  const { manager, pluginRoot, state } = fixture(t);
  write(path.join(pluginRoot, '.claude/skills/custom/SKILL.md'), '---\nname: custom\ndescription: test\n---\n');
  manager.syncSkills('daily@example', pluginRoot, { skills: ['./.claude/skills/custom'] }, true);
  assert.ok(state.output.includes('PASS codex plugin skill daily-example-custom'));
  assert.ok(!state.output.some(line => line.includes('daily-example-research')));
});
test('doctor reports unsupported components as SKIP without failing', t => {
  const { manager, pluginRoot, state } = fixture(t);
  manager.syncSkills('lsp@example', pluginRoot, { skills: ['./absent'] }, false);
  assert.ok(state.output.some(line => line.startsWith('SKIP') && line.includes('no portable')));
  assert.ok(state.output.some(line => line.startsWith('SKIP') && line.includes('LSP')));
  assert.ok(!state.output.some(line => line.startsWith('FAIL')));
});
test('plugin adapter refuses an existing unmanaged destination', t => {
  const { manager, pluginRoot, user } = fixture(t);
  write(path.join(user, '.agents/skills/review-example-research/SKILL.md'), 'mine');
  assert.throws(() => manager.syncSkills('review@example', pluginRoot, {}, true), /collision/);
});
test('cleared managed adapter cache is repaired without overwriting foreign links', t => {
  const { manager, pluginRoot, user } = fixture(t);
  manager.syncSkills('review@example', pluginRoot, {}, true);
  fs.rmSync(path.join(user, '.cache/devenv/codex-plugin-skills'), { recursive: true });
  manager.syncSkills('review@example', pluginRoot, {}, true);
  const target = path.join(user, '.agents/skills/review-example-research');
  assert.ok(fs.existsSync(path.join(target, 'SKILL.md')));
  fs.unlinkSync(target);
  fs.symlinkSync(path.join(user, 'foreign-missing'), target, 'junction');
  assert.throws(() => manager.syncSkills('review@example', pluginRoot, {}, true), /collision/);
});
test('plugin path traversal is rejected', t => {
  const { manager, pluginRoot, user } = fixture(t);
  write(path.join(user, 'escape/SKILL.md'), '---\nname: escape\n---\n');
  assert.throws(() => manager.syncSkills('review@example', pluginRoot, { skills: ['../escape'] }, true), /escapes/);
});
test('plugins outside manifest and disabled user choices are preserved', t => {
  const { manager, state, pluginRoot } = fixture(t);
  state.plugins.push({ id: 'extra@user', scope: 'user', enabled: true, installPath: pluginRoot }, { id: 'review@example', scope: 'user', enabled: false, installPath: pluginRoot });
  manager.plugins(true);
  assert.equal(state.plugins.length, 2);
  assert.ok(state.output.some(line => line.startsWith('WARN') && line.includes('disabled')));
  assert.ok(!state.calls.some(call => call.includes('uninstall') || call.includes('enable')));
});
test('a project-scoped plugin does not satisfy the requested user scope', t => {
  const { manager, state, pluginRoot } = fixture(t);
  state.plugins.push({ id: 'review@example', scope: 'project', installPath: pluginRoot });
  manager.plugins(true);
  assert.ok(state.calls.some(c => c.includes('install') && c.includes('user')));
});
test('marketplace source collisions fail; preexisting refs are preserved with WARN', t => {
  const { manager, state } = fixture(t);
  state.markets.push({ name: 'example', repo: 'bad/source', ref: sha });
  assert.throws(() => manager.plugins(true), /source collision/);
  state.markets[0].repo = 'org/plugins';
  state.markets[0].ref = 'main';
  manager.plugins(true);
  assert.ok(state.output.some(line => line.startsWith('WARN marketplace')));
  assert.ok(!state.calls.some(c => c.includes('marketplace') && c.includes('add')));
});
test('only the reserved official marketplace may follow its required main branch', t => {
  const { manager, manifest, state } = fixture(t);
  manifest.marketplaces[0] = { name: 'claude-plugins-official', repo: 'anthropics/claude-plugins-official', ref: 'main', plugins: [] };
  state.markets.push({ ...manifest.marketplaces[0] });
  assert.doesNotThrow(() => manager.plugins(true));
  manifest.marketplaces[0].repo = 'other/repo';
  assert.throws(() => manager.plugins(true), /full commit SHA/);
});
test('MCP uses Claude user scope and writes Codex config without triggering OAuth', t => {
  const { manager, state, user } = fixture(t);
  manager.servers(true, true, true);
  assert.ok(state.calls.some(c => c.join(' ') === 'claude mcp add --scope user --transport http context7 https://mcp.context7.com/mcp'));
  assert.ok(!state.calls.some(c => c[0] === 'codex' && c.includes('add')));
  assert.match(fs.readFileSync(path.join(user, '.codex/config.toml'), 'utf8'), /url = "https:\/\/mcp.context7.com\/mcp"/);
});
test('adding Codex MCP preserves existing configuration bytes and is idempotent', t => {
  const { manager, user } = fixture(t);
  const config = path.join(user, '.codex/config.toml');
  const original = '# keep comment\nmodel = "example"\n[mcp_servers.my_server]\nurl = "https://user.example"\n';
  write(config, original);
  manager.servers(true, false, true);
  const once = fs.readFileSync(config, 'utf8');
  assert.ok(once.startsWith(original));
  manager.servers(true, false, true);
  assert.equal(fs.readFileSync(config, 'utf8'), once);
});
test('Codex MCP respects CODEX_HOME and refuses inline tables without rewriting them', t => {
  const { user } = fixture(t);
  const codexHome = path.join(user, 'alternate-codex');
  const config = path.join(codexHome, 'config.toml');
  const original = 'mcp_servers = { mine = { url = "https://mine.example" } }\n';
  write(config, original);
  const manager = createManager({ user, env: { CODEX_HOME: codexHome }, json: () => [], run: () => null, output: () => {} });
  assert.throws(() => manager.servers(true, false, true), /inline/);
  assert.equal(fs.readFileSync(config, 'utf8'), original);
  assert.ok(!fs.existsSync(path.join(user, '.codex/config.toml')));
});
test('Codex MCP writes to a configured CODEX_HOME instead of the default directory', t => {
  const options = { env: {} };
  const { user, manager } = fixture(t, { options });
  options.env.CODEX_HOME = path.join(user, 'custom-codex');
  manager.servers(true, false, true);
  assert.match(fs.readFileSync(path.join(options.env.CODEX_HOME, 'config.toml'), 'utf8'), /mcp_servers/);
  assert.ok(!fs.existsSync(path.join(user, '.codex/config.toml')));
});
test('existing MCP configuration is never replaced', t => {
  const { manager, state } = fixture(t);
  state.mcp['claude/context7'] = 'https://mine.invalid';
  state.mcp['codex/context7'] = 'https://mine.invalid';
  manager.servers(true, true, true);
  assert.ok(state.calls.every(c => !c.includes('add')));
  assert.equal(state.output.filter(line => line.startsWith('WARN')).length, 2);
});
test('doctor is read-only and returns nonzero for missing required components', t => {
  const { manager, state } = fixture(t);
  assert.equal(manager.execute(false), 1);
  assert.ok(state.calls.every(call => !call.includes('install') && !call.includes('add')));
  assert.ok(state.output.includes('FAIL claude MISSING'));
  assert.ok(state.output.some(line => line.startsWith('FAIL codex skill standalone')));
});
test('npm CI skip performs zero external calls', t => {
  const { manager, state } = fixture(t, { options: { env: { DEVENV_SKIP_NPM_INSTALL: '1' } } });
  assert.equal(manager.execute(true), 0);
  assert.equal(state.calls.length, 0);
});
test('per-CLI CI skips suppress npm installs', t => {
  const { manager, state } = fixture(t, { options: { manifest: { skills: [], marketplaces: [] }, mcp: [],
    env: { DEVENV_SKIP_CLAUDE_INSTALL: '1', DEVENV_SKIP_CODEX_INSTALL: '1' } } });
  assert.equal(manager.execute(true), 0);
  assert.ok(state.calls.every(c => c[0] !== 'npm'));
});
test('pinned CLI versions reach npm and drift is verified', t => {
  const { user, run } = fixture(t);
  const file = path.join(user, 'versions.txt');
  write(file, 'claude.version=1.2.3\nclaude.package=@anthropic-ai/claude-code\ncodex.version=1.2.3\ncodex.package=@openai/codex\n');
  const manager = createManager({ user, run, manifest: { skills: [], marketplaces: [] }, mcp: [], json: () => [],
    env: { DEVENV_TOOL_VERSIONS_FILE: file }, output: () => {} });
  assert.equal(manager.execute(true), 0);
});
test('npm failure propagates instead of marking installation successful', t => {
  const { user } = fixture(t);
  const manager = createManager({ user, manifest: { skills: [], marketplaces: [] }, mcp: [], json: () => [], env: {},
    run: (tool) => { if (tool === 'npm') throw new Error('npm install failed'); return null; }, output: () => {} });
  assert.throws(() => manager.execute(true), /npm install failed/);
});
test('a newly installed CLI with a wrong version fails validation', t => {
  const { user, run } = fixture(t, { installVersion: '9.9.9' });
  const file = path.join(user, 'versions.txt');
  write(file, 'claude.version=1.2.3\nclaude.package=@anthropic-ai/claude-code\n');
  const manager = createManager({ user, run, env: { DEVENV_TOOL_VERSIONS_FILE: file }, output: () => {} });
  assert.throws(() => manager.execute(true), /installed version differs/);
});
test('existing pinned CLI drift warns without reinstalling', t => {
  const { user, run, state } = fixture(t, { cli: { claude: '9.9.9', codex: '9.9.9' } });
  const file = path.join(user, 'versions.txt');
  write(file, 'claude.version=1.2.3\ncodex.version=1.2.3\n');
  const lines = [];
  const manager = createManager({ user, run, env: { DEVENV_TOOL_VERSIONS_FILE: file },
    manifest: { skills: [], marketplaces: [] }, mcp: [], json: () => [], output: line => lines.push(line) });
  assert.equal(manager.execute(true), 0);
  assert.equal(lines.filter(line => line.startsWith('WARN')).length, 2);
  assert.ok(state.calls.every(c => c[0] !== 'npm'));
});
test('command runner supports real PATH shims and propagates external failures', t => {
  const { user } = fixture(t);
  const stubs = path.join(user, 'bin');
  const windows = process.platform === 'win32';
  const file = path.join(stubs, windows ? 'ai-test-tool.cmd' : 'ai-test-tool');
  write(file, windows ? '@echo off\r\nif "%~1"=="fail" exit /b 7\r\necho %~1\r\n' : '#!/bin/sh\n[ "$1" = fail ] && exit 7\nprintf "%s\\n" "$1"\n');
  fs.chmodSync(file, 0o755);
  const before = process.env.PATH;
  process.env.PATH = stubs + path.delimiter + before;
  try {
    assert.equal(command('ai-test-tool', ['two words']), 'two words');
    assert.equal(command('ai-test-tool', ['fail'], true), null);
    assert.throws(() => command('ai-test-tool', ['fail']), /failed \(7\)/);
  } finally { process.env.PATH = before; }
});
test('support tools install pinned LSP runtimes and browser CLI, then reuse them', t => {
  const manifest = JSON.parse(fs.readFileSync(path.join(root, 'config/ai/manifest.json')));
  const { manager, state } = fixture(t, { options: { manifest, browserPaths: [], isArch: false } });
  manager.supportTools(true);
  assert.deepEqual(Object.keys(state.cli).sort(), ['agent-browser', 'pyright', 'tsc', 'typescript-language-server']);
  assert.equal(state.calls.filter(call => call[0] === 'npm').length, 4);
  assert.ok(state.calls.some(call => call.join(' ') === 'npm install -g typescript@6.0.3'));
  assert.ok(state.output.includes('PASS agent-browser browser available'));
  state.calls.length = 0;
  manager.supportTools(true);
  assert.ok(state.calls.every(call => !call.includes('install')));
});
test('doctor reports each missing support binary without installing or touching browser state', t => {
  const manifest = JSON.parse(fs.readFileSync(path.join(root, 'config/ai/manifest.json')));
  const { manager, state, user } = fixture(t, { options: { manifest, browserPaths: [] } });
  manager.supportTools(false);
  for (const tool of manifest.tools) assert.ok(state.output.includes(`FAIL ${tool.name} MISSING`));
  assert.ok(state.calls.every(call => call[1] === '--version'));
  assert.ok(!fs.existsSync(path.join(user, '.agent-browser')));
});
test('browser install uses upstream system dependencies only for Linux', t => {
  for (const platform of ['linux', 'darwin', 'win32']) {
    const { manager, state } = fixture(t, { options: { platform, browserPaths: [], isArch: false } });
    assert.equal(manager.browser(true), true);
    assert.deepEqual(state.calls, [['agent-browser', 'install', ...(platform === 'linux' ? ['--with-deps'] : [])]]);
  }
});
test('browser doctor is read-only and a cleared browser cache is repaired on install', t => {
  const { manager, user, state } = fixture(t, { options: { browserPaths: [], isArch: false } });
  assert.equal(manager.browser(false), false);
  assert.equal(state.calls.length, 0);
  manager.browser(true);
  fs.rmSync(path.join(user, '.agent-browser/browsers'), { recursive: true });
  state.calls.length = 0;
  assert.equal(manager.browser(true), true);
  assert.equal(state.calls.length, 1);
});
test('custom browser override is reused or reported invalid without downloading replacements', t => {
  const options = { env: { AGENT_BROWSER_EXECUTABLE_PATH: 'missing-custom-chrome' }, browserPaths: [] };
  const { manager, user, state } = fixture(t, { options });
  assert.equal(manager.browser(true), false);
  assert.equal(state.calls.length, 0);
  options.env.AGENT_BROWSER_EXECUTABLE_PATH = path.join(user, 'custom-chrome');
  write(options.env.AGENT_BROWSER_EXECUTABLE_PATH, 'custom browser fixture');
  assert.equal(manager.browser(true), true);
  assert.equal(state.calls.length, 0);
});
test('Arch uses its official Chromium package instead of unsupported --with-deps', t => {
  const options = { platform: 'linux', browserPaths: [], isArch: true };
  const { user, state } = fixture(t);
  const browserPath = path.join(user, 'arch-chromium');
  const calls = [];
  const manager = createManager({ user, env: {}, ...options, browserPaths: [browserPath], output: line => state.output.push(line),
    run: (tool, args) => { calls.push([tool, ...args]); write(browserPath, 'Arch Chromium fixture'); return ''; } });
  assert.equal(manager.browser(true), true);
  assert.ok(calls[0].includes('pacman'));
  assert.deepEqual(calls[0].slice(-4), ['-S', '--needed', '--noconfirm', 'chromium']);
  assert.ok(!calls[0].includes('--with-deps'));
});
test('CI can skip browser downloads while doctor still reports a missing browser', t => {
  const { manager, state } = fixture(t, { options: { env: { DEVENV_SKIP_BROWSER_INSTALL: '1' }, browserPaths: [] } });
  assert.equal(manager.browser(true), false);
  assert.ok(state.output.includes('SKIP agent-browser browser MISSING (DEVENV_SKIP_BROWSER_INSTALL=1)'));
  assert.equal(state.calls.length, 0);
  manager.browser(false);
  assert.ok(state.output.includes('FAIL agent-browser browser MISSING'));
});
test('CLI/browser CI skip preserves LSP installation and does not hide doctor failures', t => {
  const manifest = JSON.parse(fs.readFileSync(path.join(root, 'config/ai/manifest.json')));
  const { manager, state } = fixture(t, { options: { manifest, env: { DEVENV_SKIP_AGENT_BROWSER_INSTALL: '1' }, browserPaths: [] } });
  manager.supportTools(true);
  assert.equal(state.calls.filter(call => call[0] === 'npm').length, 3);
  assert.ok(!state.calls.some(call => call[0] === 'agent-browser'));
  assert.ok(state.output.includes('SKIP agent-browser CLI/browser (DEVENV_SKIP_AGENT_BROWSER_INSTALL=1)'));
  manager.supportTools(false);
  assert.ok(state.output.includes('FAIL agent-browser MISSING'));
});

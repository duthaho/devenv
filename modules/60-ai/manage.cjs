// Shared Node runtime: Bash and PowerShell reconcile exactly the same user state.
'use strict';
const fs = require('node:fs');
const path = require('node:path');
const os = require('node:os');
const crypto = require('node:crypto');
const { spawnSync } = require('node:child_process');
const root = path.resolve(__dirname, '../..');
const readJson = file => JSON.parse(fs.readFileSync(file, 'utf8').replace(/^\uFEFF/, ''));
const exists = file => fs.existsSync(file);
const lexists = file => { try { fs.lstatSync(file); return true; } catch (e) { if (e.code === 'ENOENT') return false; throw e; } };
const mkdir = dir => fs.mkdirSync(dir, { recursive: true });
const slug = value => {
  if (!/^[a-z0-9][a-z0-9._-]*$/.test(value)) throw new Error(`Invalid name: ${value}`);
  return value;
};
function writeChanged(file, data) {
  if (exists(file) && fs.readFileSync(file, 'utf8') === data) return;
  mkdir(path.dirname(file));
  fs.writeFileSync(file, data);
}
function command(tool, args, optional = false) {
  // npm and npx are .cmd shims on Windows. Quote each argument and reject cmd
  // expansions rather than interpolating unchecked manifest/path values.
  const windows = process.platform === 'win32';
  const quote = arg => {
    if (/["%\r\n!^&|<>]/.test(arg)) throw new Error('Unsupported cmd.exe argument');
    return `"${arg}"`;
  };
  const result = spawnSync(tool, windows ? args.map(quote) : args, {
    encoding: 'utf8', shell: windows, windowsHide: true, timeout: 600000,
    maxBuffer: 16 * 1024 * 1024, stdio: ['ignore', 'pipe', 'pipe'],
    env: { ...process.env, DISABLE_TELEMETRY: '1' },
  });
  if (result.error || result.status !== 0) {
    if (optional) return null;
    // Never echo external command output: MCP configuration may contain secrets.
    throw new Error(`${tool} ${args.slice(0, 2).join(' ')} failed (${result.error?.code || result.status})`);
  }
  return result.stdout.trim();
}
function jsonCommand(tool, args) {
  const result = command(tool, args);
  try { return JSON.parse(result); } catch { throw new Error(`${tool} returned invalid JSON for ${args.join(' ')}`); }
}
function createManager({ user = os.homedir(), run = command, json = jsonCommand,
  manifest = readJson(path.join(root, 'config/ai/manifest.json')),
  mcp = readJson(path.join(root, 'config/claude/mcp-servers.json')),
  env = process.env, output = console.log, platform = process.platform,
  browserPaths, isArch = exists('/usr/bin/pacman') } = {}) {
  const claudeDir = env.CLAUDE_CONFIG_DIR || path.join(user, '.claude');
  const codexSkills = path.join(user, '.agents/skills');
  const claudeSkills = path.join(claudeDir, 'skills');
  const lockFile = env.XDG_STATE_HOME ? path.join(env.XDG_STATE_HOME, 'skills/.skill-lock.json') : path.join(user, '.agents/.skill-lock.json');
  const cache = path.join(env.DEVENV_CACHE_DIR || path.join(user, '.cache/devenv'), 'codex-plugin-skills');
  let failed = false;
  const report = (status, label) => { output(`${status} ${label}`); if (status === 'FAIL') failed = true; };
  const versions = Object.fromEntries(fs.readFileSync(env.DEVENV_TOOL_VERSIONS_FILE || path.join(root, 'config/tool-versions.txt'), 'utf8')
    .split(/\r?\n/).filter(line => line && !line.startsWith('#')).map(line => { const i = line.indexOf('='); return [line.slice(0, i), line.slice(i + 1)]; }));
  function cli(tool, install, executable = tool) {
    const skipped = ['claude', 'codex'].includes(tool) && env[`DEVENV_SKIP_${tool.toUpperCase()}_INSTALL`] === '1';
    let version = run(executable, ['--version'], true);
    const pin = versions[`${tool}.version`];
    if (!version && install && !skipped) {
      const pkg = versions[`${tool}.package`];
      if (!pkg || !pin) throw new Error(`Missing manifest version/package: ${tool}`);
      run('npm', ['install', '-g', pin === 'latest' ? pkg : `${pkg}@${pin}`]);
      version = run(executable, ['--version']);
      if (pin !== 'latest' && version.match(/\d+\.\d+\.\d+/)?.[0] !== pin) throw new Error(`${tool} installed version differs from manifest`);
    }
    if (!version) {
      report(install && skipped ? 'SKIP' : 'FAIL', `${tool} MISSING`);
      return false;
    }
    report(pin !== 'latest' && version.match(/\d+\.\d+\.\d+/)?.[0] !== pin ? 'WARN' : 'PASS', `${tool} ${version.split('\n')[0]}`);
    return true;
  }
  function browser(install) {
    // Match the managed layouts in agent-browser 0.45's install.rs. This is a
    // filesystem check: upstream `doctor` auto-cleans daemon files, so it must
    // not be used by our read-only doctor or by a repeat-run readiness check.
    function findBrowser() {
      const valid = file => { try { return fs.statSync(file).isFile(); } catch { return false; } };
      if (env.AGENT_BROWSER_EXECUTABLE_PATH) return valid(env.AGENT_BROWSER_EXECUTABLE_PATH) ? env.AGENT_BROWSER_EXECUTABLE_PATH : null;
      const managed = path.join(user, '.agent-browser/browsers');
      const relative = platform === 'win32' ? ['chrome.exe', 'chrome-win64/chrome.exe']
        : platform === 'darwin' ? ['Google Chrome for Testing.app/Contents/MacOS/Google Chrome for Testing',
          'chrome-mac-arm64/Google Chrome for Testing.app/Contents/MacOS/Google Chrome for Testing',
          'chrome-mac-x64/Google Chrome for Testing.app/Contents/MacOS/Google Chrome for Testing']
          : ['chrome', 'chrome-linux64/chrome', 'chrome-linux-arm64/chrome'];
      if (exists(managed)) {
        for (const dir of fs.readdirSync(managed).filter(name => name.startsWith('chrome-')).sort().reverse()) {
          for (const rel of relative) { const file = path.join(managed, dir, rel); if (valid(file)) return file; }
        }
      }
      const defaults = platform === 'win32' ? [env.PROGRAMFILES || env.ProgramFiles, env['PROGRAMFILES(X86)'], env.LOCALAPPDATA]
        .filter(Boolean).map(dir => path.join(dir, 'Google/Chrome/Application/chrome.exe'))
        : platform === 'darwin' ? ['/Applications/Google Chrome.app/Contents/MacOS/Google Chrome',
          path.join(user, 'Applications/Google Chrome.app/Contents/MacOS/Google Chrome')]
          : ['/usr/bin/google-chrome', '/usr/bin/google-chrome-stable', '/usr/bin/chromium', '/usr/bin/chromium-browser', '/snap/bin/chromium'];
      return (browserPaths || defaults).find(valid) || null;
    }
    let installed = findBrowser();
    if (!installed && install && env.DEVENV_SKIP_BROWSER_INSTALL === '1') {
      report('SKIP', 'agent-browser browser MISSING (DEVENV_SKIP_BROWSER_INSTALL=1)');
      return false;
    }
    if (!installed && install && !env.AGENT_BROWSER_EXECUTABLE_PATH) {
      if (platform === 'linux' && isArch) {
        // Upstream --with-deps supports apt/dnf/yum only. Arch's official
        // Chromium package supplies its browser and matching system libraries.
        const args = ['-S', '--needed', '--noconfirm', 'chromium'];
        if (process.getuid?.() === 0) run('pacman', args);
        else run('sudo', ['pacman', ...args]);
      } else run('agent-browser', ['install', ...(platform === 'linux' ? ['--with-deps'] : [])]);
      installed = findBrowser();
    }
    report(installed ? 'PASS' : 'FAIL', `agent-browser browser ${installed ? 'available' : 'MISSING'}${!installed && env.AGENT_BROWSER_EXECUTABLE_PATH ? ' (check AGENT_BROWSER_EXECUTABLE_PATH)' : ''}`);
    return !!installed;
  }
  function supportTools(install) {
    for (const tool of manifest.tools || []) {
      if (tool.name === 'agent-browser' && install && env.DEVENV_SKIP_AGENT_BROWSER_INSTALL === '1') {
        report('SKIP', 'agent-browser CLI/browser (DEVENV_SKIP_AGENT_BROWSER_INSTALL=1)');
        continue;
      }
      const ready = cli(slug(tool.name), install, slug(tool.command));
      if (tool.name === 'agent-browser') {
        if (ready) browser(install);
        else report('FAIL', 'agent-browser browser: CLI MISSING');
      }
    }
  }
  function standalone(install) {
    let lock = exists(lockFile) ? readJson(lockFile).skills || {} : {};
    for (const source of manifest.skills) {
      if (!/^[\w.-]+\/[\w.-]+$/.test(source.repo) || !/^[a-f0-9]{40}$/.test(source.ref)) throw new Error('Skill sources require a repository and full commit SHA');
      const pending = [];
      for (const name of source.names) {
        slug(name);
        const entry = lock[name];
        const matching = entry && entry.source.toLowerCase() === source.repo.toLowerCase();
        if (install && ((entry && !matching) || (!entry && [codexSkills, claudeSkills].some(dir => lexists(path.join(dir, name)))))) {
          throw new Error(`Skill collision: ${name}; move/rename the existing skill before retrying`);
        }
        const pinned = matching && (entry.commit === source.ref || entry.ref === source.ref);
        if (!pinned || ![codexSkills, claudeSkills].every(dir => exists(path.join(dir, name, 'SKILL.md')))) pending.push(name);
      }
      if (install && pending.length) {
        run('npx', ['--yes', `skills@${manifest.skillsCliVersion}`, 'add', `${source.repo}@${source.ref}`,
          '--global', '--agent', 'claude-code', 'codex', '--skill', ...pending, '--yes']);
        lock = readJson(lockFile).skills || {};
      }
      for (const name of source.names) {
        const entry = lock[name];
        const pinned = entry?.source.toLowerCase() === source.repo.toLowerCase() && (entry.commit === source.ref || entry.ref === source.ref);
        for (const [agent, dir] of [['claude', claudeSkills], ['codex', codexSkills]]) {
          report(exists(path.join(dir, name, 'SKILL.md')) ? pinned ? 'PASS' : 'WARN' : 'FAIL', `${agent} skill ${name}${pinned ? '' : ' (lock pin missing or different)'}`);
        }
      }
    }
  }
  function skillFolders(pluginRoot, entry, plugin) {
    const config = plugin.skills || entry.skills;
    const starts = config ? (Array.isArray(config) ? config : [config]) : ['skills'];
    const result = new Set();
    const base = fs.realpathSync(pluginRoot);
    function scan(dir) {
      if (!exists(dir)) return;
      const real = fs.realpathSync(dir);
      if (real !== base && !real.startsWith(base + path.sep)) throw new Error('Plugin skill escapes plugin root');
      if (exists(path.join(dir, 'SKILL.md'))) { result.add(real); return; }
      for (const child of fs.readdirSync(dir, { withFileTypes: true })) {
        if (child.isDirectory() && !child.name.startsWith('.')) scan(path.join(dir, child.name));
      }
    }
    for (const start of starts) scan(path.resolve(base, start));
    return [...result].sort();
  }
  function syncSkills(id, location, entry, install) {
    if (!location || !exists(location)) { report('FAIL', `codex plugin ${id}: installed directory MISSING`); return; }
    const pluginFile = path.join(location, '.claude-plugin/plugin.json');
    const plugin = exists(pluginFile) ? readJson(pluginFile) : {};
    const folders = skillFolders(location, entry, plugin);
    for (const folder of folders) {
      const original = fs.readFileSync(path.join(folder, 'SKILL.md'), 'utf8');
      const frontmatter = original.match(/^---\r?\n[\s\S]*?\r?\n---/);
      const name = frontmatter?.[0].match(/^name:\s*["']?([a-z0-9._-]+)["']?\s*$/m)?.[1];
      if (!name) throw new Error(`Skill has no supported frontmatter name: ${id}/${path.basename(folder)}`);
      const qualified = slug(`${id.replace('@', '-')}-${name}`);
      const target = path.join(codexSkills, qualified);
      // Namespace the metadata too: Codex discovers frontmatter names, not just folders.
      const digest = crypto.createHash('sha256').update(folder + original).digest('hex').slice(0, 16);
      const adapter = path.join(cache, qualified, digest);
      const body = original.replace(frontmatter[0], frontmatter[0].replace(/^name:.*$/m, `name: ${qualified}`));
      const sameLink = lexists(target) && fs.lstatSync(target).isSymbolicLink() && exists(target) && exists(adapter) && fs.realpathSync(target) === fs.realpathSync(adapter);
      if (install && !sameLink) {
        if (lexists(target)) {
          const stat = fs.lstatSync(target);
          const old = stat.isSymbolicLink() ? (exists(target) ? fs.realpathSync(target)
            : path.resolve(path.dirname(target), fs.readlinkSync(target))) : '';
          if (!old.startsWith(path.resolve(cache) + path.sep)) throw new Error(`Codex skill collision: ${qualified}`);
          fs.unlinkSync(target);
        }
        mkdir(adapter);
        writeChanged(path.join(adapter, 'SKILL.md'), body);
        for (const file of fs.readdirSync(folder, { withFileTypes: true })) {
          if (file.name === 'SKILL.md') continue;
          const dest = path.join(adapter, file.name);
          if (!lexists(dest)) {
            if (process.platform === 'win32' && !file.isDirectory()) fs.copyFileSync(path.join(folder, file.name), dest);
            else fs.symlinkSync(path.join(folder, file.name), dest, file.isDirectory() ? 'junction' : 'file');
          }
        }
        mkdir(codexSkills);
        fs.symlinkSync(adapter, target, 'junction');
      }
      const linked = exists(adapter) && lexists(target) && fs.lstatSync(target).isSymbolicLink()
        && exists(target) && fs.realpathSync(target) === fs.realpathSync(adapter);
      report(linked && exists(path.join(target, 'SKILL.md')) && fs.readFileSync(path.join(target, 'SKILL.md'), 'utf8') === body ? 'PASS' : 'FAIL', `codex plugin skill ${qualified}`);
    }
    if (!folders.length) report('SKIP', `codex plugin ${id}: no portable SKILL.md`);
    report('SKIP', `codex plugin ${id}: commands/agents/hooks/LSP/MCP and Claude runtime variables are not ported`);
  }
  function plugins(install) {
    let markets = json('claude', ['plugin', 'marketplace', 'list', '--json']);
    let installed = json('claude', ['plugin', 'list', '--json']);
    if (!Array.isArray(markets) || !Array.isArray(installed)) throw new Error('Unsupported Claude plugin list JSON');
    for (const market of manifest.marketplaces) {
      slug(market.name);
      // Claude reserves this name and explicitly rejects commit SHAs for it.
      const officialBranch = market.name === 'claude-plugins-official'
        && market.repo === 'anthropics/claude-plugins-official' && market.ref === 'main';
      if (!/^[\w.-]+\/[\w.-]+$/.test(market.repo) || (!/^[a-f0-9]{40}$/.test(market.ref) && !officialBranch)) throw new Error('Third-party marketplaces require a repository and full commit SHA');
      let found = markets.find(item => item.name === market.name);
      if (found && found.repo !== market.repo) throw new Error(`Marketplace source collision: ${market.name}`);
      if (!found && install) {
        run('claude', ['plugin', 'marketplace', 'add', `${market.repo}#${market.ref}`, '--scope', 'user']);
        markets = json('claude', ['plugin', 'marketplace', 'list', '--json']);
        found = markets.find(item => item.name === market.name);
      }
      report(found ? found.ref === market.ref ? 'PASS' : 'WARN' : 'FAIL', `marketplace ${market.name}${found && found.ref !== market.ref ? ' (existing ref preserved; differs from manifest)' : ''}`);
      const catalogFile = found?.installLocation && path.join(found.installLocation, '.claude-plugin/marketplace.json');
      const catalog = catalogFile && exists(catalogFile) ? readJson(catalogFile) : { plugins: [] };
      for (const name of market.plugins) {
        slug(name);
        const id = `${name}@${market.name}`;
        let item = installed.find(item => item.id === id && item.scope === 'user');
        if (!item && install) {
          run('claude', ['plugin', 'install', id, '--scope', 'user']);
          installed = json('claude', ['plugin', 'list', '--json']);
          item = installed.find(item => item.id === id && item.scope === 'user');
        }
        report(item ? item.enabled === false ? 'WARN' : 'PASS' : 'FAIL', `claude plugin ${id}${item?.enabled === false ? ' (disabled; user choice preserved)' : ''}`);
        if (item) syncSkills(id, item.installPath, catalog.plugins.find(plugin => plugin.name === name) || {}, install);
      }
    }
  }
  function servers(install, hasClaude, hasCodex) {
    for (const entry of mcp) {
      slug(entry.name);
      if (entry.json.type !== 'http' || typeof entry.json.url !== 'string') throw new Error('Only keyless HTTP MCP entries are supported');
      for (const [tool, available] of [['claude', hasClaude], ['codex', hasCodex]]) {
        if (!available) {
          report(install && env[`DEVENV_SKIP_${tool.toUpperCase()}_INSTALL`] === '1' ? 'SKIP' : 'FAIL', `${tool} MCP ${entry.name}: CLI MISSING`);
          continue;
        }
        let present = run(tool, ['mcp', 'get', entry.name, ...(tool === 'codex' ? ['--json'] : [])], true);
        if (present === null && install) {
          if (tool === 'claude') run(tool, ['mcp', 'add', '--scope', 'user', '--transport', 'http', entry.name, entry.json.url]);
          else {
            // `codex mcp add --url` can initiate OAuth. Configuration is the
            // documented alternative and keeps bootstrap strictly login-free.
            const configured = json('codex', ['mcp', 'list', '--json']);
            if (!Array.isArray(configured) || configured.some(server => server.name === entry.name)) throw new Error('Cannot safely inspect existing Codex MCP configuration');
            const file = path.join(env.CODEX_HOME || path.join(user, '.codex'), 'config.toml');
            const previous = exists(file) ? fs.readFileSync(file, 'utf8') : '';
            if (/^\s*(?:mcp_servers|"mcp_servers"|'mcp_servers')\s*=/m.test(previous)) throw new Error('Codex uses an inline mcp_servers table; add the manifest entry manually without replacing that table');
            mkdir(path.dirname(file));
            fs.writeFileSync(file, previous + `${previous.endsWith('\n') || !previous ? '' : '\n'}\n[mcp_servers.${JSON.stringify(entry.name)}]\nurl = ${JSON.stringify(entry.json.url)}\n`, { mode: 0o600 });
          }
          present = run(tool, ['mcp', 'get', entry.name, ...(tool === 'codex' ? ['--json'] : [])]);
        }
        report(present === null ? 'FAIL' : present.includes(entry.json.url) ? 'PASS' : 'WARN', `${tool} MCP ${entry.name}${present !== null && !present.includes(entry.json.url) ? ' (existing configuration preserved; URL differs)' : ''}`);
      }
    }
  }
  return {
    standalone, plugins, syncSkills, servers, supportTools, browser,
    execute(install) {
      if (install && env.DEVENV_SKIP_NPM_INSTALL === '1') { report('SKIP', '60-ai (DEVENV_SKIP_NPM_INSTALL=1)'); return 0; }
      const hasClaude = cli('claude', install);
      const hasCodex = cli('codex', install);
      supportTools(install);
      if (hasClaude && !(install && env.DEVENV_SKIP_CLAUDE_INSTALL === '1')) plugins(install);
      else {
        const status = install && env.DEVENV_SKIP_CLAUDE_INSTALL === '1' ? 'SKIP' : 'FAIL';
        for (const market of manifest.marketplaces) {
          report(status, `marketplace ${market.name}: Claude unavailable or skipped`);
          for (const name of market.plugins) report(status, `claude plugin ${name}@${market.name}: Claude unavailable or skipped`);
        }
      }
      standalone(install);
      servers(install, hasClaude, hasCodex);
      return failed ? 1 : 0;
    },
  };
}
module.exports = { createManager, command, writeChanged };
if (require.main === module) {
  try {
    const [major, minor] = process.versions.node.split('.').map(Number);
    if (major < 22 || (major === 22 && minor < 20)) throw new Error('Node >=22.20 required by skills CLI');
    if (!['install', 'doctor', 'plan'].includes(process.argv[2])) throw new Error('Usage: manage.cjs install|doctor|plan');
    if (process.argv[2] === 'plan') {
      const manifest = readJson(path.join(root, 'config/ai/manifest.json'));
      const tools = new Set(['claude', 'codex', ...(manifest.tools || []).map(tool => tool.name)]);
      console.log(JSON.stringify({ cliVersions: fs.readFileSync(path.join(root, 'config/tool-versions.txt'), 'utf8')
        .split(/\r?\n/).filter(line => tools.has(line.split('.')[0])), ...manifest,
      mcp: readJson(path.join(root, 'config/claude/mcp-servers.json')) }, null, 2));
    } else process.exitCode = createManager().execute(process.argv[2] === 'install');
  } catch (error) { console.error(`FAIL 60-ai: ${error.message}`); process.exitCode = 1; }
}

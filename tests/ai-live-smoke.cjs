// Run only on disposable CI hosts AFTER the first AI installation.
'use strict';
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const assert = require('node:assert/strict');
const { createManager, command } = require('../modules/60-ai/manage.cjs');
const manifest = JSON.parse(fs.readFileSync(path.join(__dirname, '../config/ai/manifest.json')));
assert.equal(manifest.marketplaces.length, 2);
assert.equal(manifest.marketplaces.flatMap(m => m.plugins).length, 7);
assert.deepEqual(manifest.skills.flatMap(s => s.names), ['agent-browser']);
const user = os.homedir();
const files = ['.agents/.skill-lock.json', '.claude/plugins/installed_plugins.json',
  '.claude/plugins/known_marketplaces.json', '.claude/settings.json', '.claude.json', '.codex/config.toml'];
const snapshot = () => Object.fromEntries(files.map(file => {
  const full = path.join(user, file);
  return [file, fs.existsSync(full) ? fs.readFileSync(full, 'utf8') : null];
}));
const before = snapshot();
assert.equal(createManager().execute(true), 0, 'second installation must pass');
assert.deepEqual(snapshot(), before, 'second installation must preserve user configuration');
assert.equal(createManager().execute(false), 0, 'doctor must pass after reconciliation');
const session = `devenv-ai-smoke-${process.pid}`;
let opened = false;
try {
  command('agent-browser', ['--session', session, 'open', 'about:blank']);
  opened = true;
  assert.equal(command('agent-browser', ['--session', session, 'get', 'url']), 'about:blank');
} finally {
  const closed = command('agent-browser', ['--session', session, 'close'], true);
  if (opened && closed === null) throw new Error('Could not close the AI smoke browser session');
}
console.log('PASS AI live install (2 marketplaces, 7 plugins, 1 skill), repeat-run state, doctor and browser launch');

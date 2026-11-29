// Run only on disposable CI hosts AFTER the first AI installation.
'use strict';
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const assert = require('node:assert/strict');
const { createManager } = require('../modules/60-ai/manage.cjs');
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
console.log('PASS AI live install, repeat-run configuration and doctor');

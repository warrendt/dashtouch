const fs = require('node:fs');
const vm = require('node:vm');
const assert = require('node:assert/strict');
const noop = () => {};
const page = {
  document: {getElementById: () => ({}), querySelector: () => ({addEventListener: noop}), addEventListener: noop},
  window: {addEventListener: noop}, location: {hash: ''}, setInterval: noop, setTimeout: noop,
  fetch: () => new Promise(noop),
};
vm.runInNewContext(fs.readFileSync(`${__dirname}/../web/app.js`, 'utf8'), page);
const snapshots = JSON.parse(fs.readFileSync(0, 'utf8'));
const labels = snapshots.map(s => page.computeRingState(s).label);
assert.match(labels[0], /Reading/);
assert.match(labels[1], /secure input/i);
assert.equal(labels[2], labels[1]);
assert.match(labels[3], /Reading/);
assert.match(labels[4], /reach your Mac/);
assert.match(labels[5], /stopped/i);
assert.match(labels[6], /Reading/);
const blocked = snapshots[2];
assert.match(page.computeRingState({...blocked, pairing_issue: 'mismatch'}).label, /isn't paired with this Mac/);
for (const [match_denial, pattern] of [['paused', /paused/i], ['unsupported_focus', /supported/i],
    ['unavailable', /verify/i], ['stopped', /stopped/i]]) {
  const state = page.computeRingState({...blocked, match_denial});
  assert.match(state.label, pattern);
  assert.match(state.label, /focus.*clear.*touch/i);
  assert.notEqual(state.cls, 'ring--match');
}
assert.equal(page.computeRingState({...blocked, connected: false}).cls, 'ring--dark');
assert.equal(page.computeRingState({...blocked, sensor: 'fail'}).cls, 'ring--boot-fail');

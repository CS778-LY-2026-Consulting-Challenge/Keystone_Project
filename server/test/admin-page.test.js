import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import vm from 'node:vm';
import { MIN_GHOST_BOMB_COOLDOWN_MS } from '../src/game.js';

test('the admin settings form accepts the minimum ghost cooldown', () => {
  const html = readFileSync(new URL('../src/admin-page/index.html', import.meta.url), 'utf8');
  const field = html.match(/<input id="ghost-cooldown"[^>]*>/)?.[0];
  assert.ok(field);
  const seconds = Number(field.match(/\bmin="([^"]+)"/)?.[1]);
  assert.equal(seconds * 1000, MIN_GHOST_BOMB_COOLDOWN_MS);
});

// Run the real download handler while controlling when the response body arrives.
const source = readFileSync(new URL('../src/admin-page/admin-page.js', import.meta.url), 'utf8');
const handler = source.slice(source.indexOf('function downloadLog() {'), source.indexOf('// --- Tabs, dialog'));

for (const changed of [false, true]) {
  test(`log download ${changed ? 'discards an earlier session response' : 'completes in the current session'}`, async () => {
    let release, pending;
    const effects = [];
    const body = new Promise(resolve => { release = resolve; });
    const context = vm.createContext({
      session: 1,
      t: key => key,
      act: (done, request) => { pending = request(); },
      api: async () => ({ blob: () => body }),
      document: {
        createElement: () => { effects.push('link'); return { click() { effects.push('click'); }, remove() {} }; },
        body: { append() {} },
      },
      URL: { createObjectURL() { effects.push('url'); return 'blob:log'; }, revokeObjectURL() {} },
      setTimeout() {},
    });
    vm.runInContext(handler + '\ndownloadLog();', context);
    await Promise.resolve();
    if (changed) context.session++;
    release(new Blob(['previous session log']));
    await pending;
    assert.deepEqual(effects, changed ? [] : ['link', 'url', 'click']);
  });
}

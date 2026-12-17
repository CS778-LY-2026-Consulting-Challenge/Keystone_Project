import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import vm from 'node:vm';

test('the loading page caps canvas area on resize even below 0.25×', () => {
  const html = readFileSync(new URL('../../client/web/loading_page.html', import.meta.url), 'utf8');
  const script = html.slice(html.indexOf('const MAX_PIXEL_RATIO'), html.indexOf('const GODOT_CONFIG'));
  let native = 1.5;
  const window = { get devicePixelRatio() { return native; } };
  vm.runInNewContext(script, { window, Window: class {} });
  for (const [width, height, expected] of [
    [1280, 720, 1.5], [1920, 1080, 4 / 3], [2560, 1440, 1],
    [10240, 5760, 0.25], [11520, 6480, 2 / 9], [7680, 4320, 1 / 3],
  ]) {
    window.innerWidth = width;
    window.innerHeight = height;
    const ratio = window.devicePixelRatio;
    assert.ok(Math.abs(ratio - expected) < 1e-12);
    assert.ok(Math.round(width * ratio) * Math.round(height * ratio) <= 2560 * 1440);
    assert.equal(window.keystoneScreenPixelRatio, native);
  }
  for (native of [0, -1, NaN, Infinity]) {
    for (const size of [0, 1080, Infinity, Number.MAX_VALUE]) {
      window.innerWidth = window.innerHeight = size;
      assert.ok(Number.isFinite(window.devicePixelRatio) && window.devicePixelRatio > 0);
    }
  }
});

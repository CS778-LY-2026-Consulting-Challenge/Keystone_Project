import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import vm from 'node:vm';

// Execute the diagnostic page's real handlers with browser event payloads.
// Network and drawing are stubbed here; actual browser smoke checks are separate.
function harness() {
  const html = readFileSync(new URL('./smoke.html', import.meta.url), 'utf8');
  const script = html.match(/<script>([\s\S]*?)<\/script>/)[1];
  const elements = new Map();
  const events = new Map();
  const sent = [];
  let socket, heartbeat;
  const element = id => {
    if (!elements.has(id)) elements.set(id, { value: '', getContext: () => ({}) });
    return elements.get(id);
  };
  class Socket {
    static OPEN = 1;
    static CLOSED = 3;
    constructor(url) {
      assert.equal(url.searchParams.get('ghostCooldown5s'), '1');
      assert.equal(url.searchParams.get('ghostDeadline'), '1');
      assert.equal(url.searchParams.get('spectatorStats'), '1');
      assert.equal(url.searchParams.get('freeMove'), '1');
      assert.equal(url.searchParams.get('aoi'), '1');
      socket = this;
      this.readyState = 1;
    }
    send(data) { sent.push(JSON.parse(data)); }
  }
  element('url').value = html.match(/id="url" value="([^"]+)"/)[1].replaceAll('&amp;', '&');
  vm.runInNewContext(script, {
    URL, location: { href: 'http://127.0.0.1:8000/smoke.html' },
    document: { getElementById: element, addEventListener() {} },
    addEventListener(type, handler) { events.set(type, handler); },
    setInterval(callback) { heartbeat = callback; }, WebSocket: Socket,
  });
  element('create').onclick(); socket.onopen();
  socket.onmessage({ data: JSON.stringify({ type: 'match_start', map: { width: 1, height: 1, tiles: '.' } }) });
  return {
    key(type, key, repeat = false) { events.get(type)({ key, repeat, target: { tagName: 'CANVAS' }, preventDefault() {} }); },
    heartbeat() { heartbeat(); }, sent,
  };
}

test('smoke page releases a key even when its keyup case changes', () => {
  for (const [down, up] of [['w', 'W'], ['W', 'w'], ['a', 'A'], ['s', 'S'], ['d', 'D']]) {
    const h = harness();
    h.key('keydown', down); assert.notEqual(h.sent.at(-1).move, 'none');
    h.key('keyup', up); assert.equal(h.sent.at(-1).move, 'none');
    const count = h.sent.length; h.heartbeat(); assert.equal(h.sent.length, count, 'released key must not be kept alive');
  }
});

test('smoke page accepts uppercase WASD and retains another held key on release', () => {
  const h = harness();
  h.key('keydown', 'W'); assert.equal(h.sent.at(-1).move, 'up');
  h.key('keydown', 'D'); assert.equal(h.sent.at(-1).move, 'right');
  h.key('keyup', 'd'); assert.equal(h.sent.at(-1).move, 'up');
  h.heartbeat(); assert.equal(h.sent.at(-1).move, 'up'); assert.equal(h.sent.at(-1).placeBomb, false);
  h.key('keyup', 'w'); assert.equal(h.sent.at(-1).move, 'none');
  h.key('keydown', 'ArrowLeft'); assert.equal(h.sent.at(-1).move, 'left');
  h.key('keyup', 'ArrowLeft'); assert.equal(h.sent.at(-1).move, 'none');
});

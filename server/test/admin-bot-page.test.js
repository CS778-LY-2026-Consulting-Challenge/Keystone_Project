import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import vm from 'node:vm';

// Execute the page's real handlers; defer network replies to reproduce tab and session races.
const source = readFileSync(new URL('../src/admin-page/admin-page.js', import.meta.url), 'utf8');
const between = (start, end) => source.slice(source.indexOf(start), source.indexOf(end));
const handlers = between('async function poll() {', 'function setBotDifficulty(')
  + between('function setBotDifficulty(', '// Runs a request from a button')
  + between('function applyMixNow(', 'function saveMixNext(');
class Unauthorized extends Error {}
const deferred = () => {
  let resolve, reject;
  const promise = new Promise((yes, no) => { resolve = yes; reject = no; });
  return { promise, resolve, reject };
};
const room = roomId => ({ roomId, matchId: `match-${roomId}`, inviteCode: roomId, phase: 'playing' });
const data = roomId => ({ ...room(roomId), bots: [{ playerId: 10, displayName: 'Bot' }] });
const reply = value => ({ json: async () => value });

function harness(overrides = {}) {
  const effects = [];
  const elements = new Map();
  const context = vm.createContext({
    session: 1, pollId: 0, pollTimer: null, token: 'test-token', POLL_MS: 2000, EVENTS_READ: 200,
    lastState: { rooms: [room('A'), room('B')] }, lastEvents: [],
    botsRoomId: 'A', botsData: data('A'), mixNowFilledFor: 'match-A', inviteCodes: new Map(),
    Unauthorized,
    currentView: () => 'bots', locale: () => 'en', hasAuthentication: () => true,
    clearTimeout() {}, setTimeout() { effects.push('schedule'); return 1; },
    render() { effects.push('render'); },
    setStatus(key) { effects.push(key); },
    askForToken() { effects.push('sign-out'); },
    loadMatchEvents() {},
    t: key => key, toast() { effects.push('toast'); }, mixText: () => '',
    readMix: () => ({ beginner: 1, regular: 0, advanced: 0 }),
    mixTotal: mix => Object.values(mix).reduce((a, b) => a + b, 0),
    $(id) {
      if (!elements.has(id)) elements.set(id, { hidden: true });
      return elements.get(id);
    },
    ...overrides,
  });
  vm.runInContext(handlers, context);
  return { context, effects };
}

for (const outcome of ['success', 'failure', 'unauthorized']) {
  test(`an older poll ${outcome} cannot overwrite or invalidate the latest page`, async () => {
    const held = deferred();
    const latestState = { rooms: [room('B')] };
    const latestBots = data('B');
    let stateCalls = 0;
    const { context, effects } = harness({
      botsRoomId: 'B',
      api: async (method, path) => {
        if (path === '/admin/api/state') return ++stateCalls === 1 ? held.promise : reply(latestState);
        if (path.startsWith('/admin/api/events')) return reply({ events: ['latest-event'] });
        return reply(latestBots);
      },
    });
    const older = context.poll();
    await context.poll();
    const before = [...effects];
    assert.deepEqual(before, ['render', 'live', 'schedule'], 'the latest poll must succeed cleanly');
    if (outcome === 'success') held.resolve(reply({ rooms: [room('A')] }));
    else held.reject(outcome === 'unauthorized' ? new Unauthorized() : new Error('old network error'));
    await older;
    assert.equal(context.lastState, latestState);
    assert.equal(context.botsData, latestBots);
    assert.deepEqual(context.lastEvents, ['latest-event']);
    assert.deepEqual(effects, before, 'stale poll must not render, sign out, update status or schedule');
    assert.equal(context.inviteCodes.has('A'), false);
  });
}

for (const changed of ['room', 'poll', 'session', 'tab']) {
  for (const outcome of ['success', 'failure', 'unauthorized']) {
    test(`a delayed bot ${outcome} is ignored after the ${changed} changes`, async () => {
      const held = deferred();
      let view = 'bots';
      const { context } = harness({ currentView: () => view, api: () => held.promise });
      const pending = context.loadBots(context.pollId, context.session);
      if (changed === 'room') context.botsRoomId = 'B';
      if (changed === 'poll') context.pollId++;
      if (changed === 'session') context.session++;
      if (changed === 'tab') view = 'overview';
      const current = context.botsData = data('B');
      if (outcome === 'success') held.resolve(reply(data('A')));
      else held.reject(outcome === 'unauthorized' ? new Unauthorized() : new Error('room disappeared'));
      await pending;
      assert.equal(context.botsData, current, 'obsolete response must neither replace nor clear the current bots');
    });
  }
}

test('bot difficulty callbacks retain the room and match that supplied their buttons', async () => {
  const writes = [];
  let pending;
  const { context } = harness({
    botsRoomId: 'B', botsData: data('B'),
    act: (done, request) => { pending = request(); },
    api: async (method, path, body) => { writes.push({ path, body: { ...body } }); },
  });
  const displayed = data('A');
  context.setBotDifficulty('advanced', displayed.bots[0], displayed);
  await pending;
  context.setBotDifficulty('beginner', null, displayed);
  await pending;
  assert.deepEqual(writes, [
    { path: '/admin/api/bots/difficulty', body: { roomId: 'A', matchId: 'match-A', difficulty: 'advanced', playerId: 10 } },
    { path: '/admin/api/bots/difficulty', body: { roomId: 'A', matchId: 'match-A', difficulty: 'beginner' } },
  ]);
});

test('rendered row and bulk buttons keep their displayed match when bot data changes', async () => {
  const callbacks = [], writes = [];
  let pending;
  const elements = new Map();
  const displayed = data('A');
  displayed.bots[0] = { ...displayed.bots[0], difficulty: 'regular', alive: true };
  const { context } = harness({
    botsData: displayed, BOT_TIERS: ['beginner', 'regular', 'advanced'], botTierFilter: 'all',
    setOptions() {},
    segmented(current, disabled, pick) { callbacks.push(pick); return { children: [] }; },
    row: cells => ({ cells: cells.map(() => ({ append() {} })) }),
    $(id) {
      if (!elements.has(id)) elements.set(id, {
        value: '', checked: false, replaceChildren() {}, append() {},
        previousElementSibling: { querySelector: () => ({}) },
      });
      return elements.get(id);
    },
    act: (done, request) => { pending = request(); },
    api: async (method, path, body) => { writes.push({ ...body }); },
  });
  vm.runInContext(between('function showBots(', '// Three buttons, one per bot tier'), context);
  context.showBots(context.lastState);
  assert.equal(callbacks.length, 2, 'one bulk control and one row control must be rendered');
  context.botsRoomId = 'B';
  context.botsData = data('B');
  callbacks[0]('advanced');
  await pending;
  callbacks[1]('beginner');
  await pending;
  assert.deepEqual(writes, [
    { roomId: 'A', matchId: 'match-A', difficulty: 'advanced' },
    { roomId: 'A', matchId: 'match-A', difficulty: 'beginner', playerId: 10 },
  ]);
});

test('the mix form binds its draft to the match returned with its bot data', () => {
  const elements = new Map();
  const { context } = harness({
    BOT_TIERS: ['beginner', 'regular', 'advanced'], language: 'en', shownMix: null,
    mixNowFilledFor: null,
    setOptions() {}, buildMixRows() {}, writeMix() {}, fillMixNext() {},
    updateMixNow() {}, updateMixNext() {},
    tallyBots: () => ({ beginner: 1, regular: 0, advanced: 0 }),
    $(id) {
      if (!elements.has(id)) elements.set(id, {
        dataset: { language: 'en' }, children: [], querySelectorAll: () => [],
      });
      return elements.get(id);
    },
  });
  const state = { rooms: [{ ...room('A'), matchId: 'newer-state-match' }], nextMatchSettings: { botMix: null } };
  vm.runInContext(between('function showMix(', 'function fillMixNext('), context);
  context.showMix(state);
  assert.equal(context.mixNowFilledFor, 'match-A');
  const rows = elements.get('mix-now-rows');
  assert.equal(rows.dataset.key, 'match-A 1');
  const writes = [];
  context.writeMix = (_, counts) => writes.push(counts);
  context.tallyBots = () => ({ beginner: 0, regular: 1, advanced: 0 });
  context.showMix(state);
  assert.equal(writes.at(-1).regular, 1);
  rows.dataset.draft = 'true';
  context.tallyBots = () => ({ beginner: 0, regular: 0, advanced: 1 });
  context.showMix(state);
  assert.equal(writes.length, 1, 'polling preserves an edited draft');
});

test('a drafted bot mix keeps its displayed match ID when fresher bot data arrives', async () => {
  let pending, sent;
  const { context } = harness({
    botsData: { ...data('A'), matchId: 'replacement-match' },
    act: (done, request) => { pending = request(); },
    api: async (method, path, body) => { sent = { ...body }; },
  });
  context.applyMixNow({ preventDefault() {} });
  await pending;
  assert.deepEqual(sent, { roomId: 'A', matchId: 'match-A', beginner: 1, regular: 0, advanced: 0 });
});

for (const changed of ['session', 'draft']) {
  test(`an old mix command cannot clear the draft after the ${changed} changes`, async () => {
    const held = deferred();
    let pending;
    const { context } = harness({
      act: (done, request) => { pending = request(); },
      api: () => held.promise,
    });
    context.applyMixNow({ preventDefault() {} });
    if (changed === 'session') context.session++;
    else context.mixNowFilledFor = 'new-draft';
    held.resolve();
    await pending;
    assert.equal(context.mixNowFilledFor, changed === 'session' ? 'match-A' : 'new-draft');
  });
}

test('ghost rows share the same difficulty controls and match ID as living bots', async () => {
  const elements = new Map(), controls = [], writes = [], rows = [];
  const displayed = data('A');
  displayed.bots = [
    { ...displayed.bots[0], alive: false, ghost: true, difficulty: 'regular', x: 4, y: 7 },
    { playerId: 11, alive: true, difficulty: 'beginner' },
    { playerId: 12, alive: false, ghost: false, difficulty: 'advanced' },
  ];
  const { context } = harness({
    botsData: displayed, BOT_TIERS: ['beginner', 'regular', 'advanced'], botTierFilter: 'all',
    setOptions() {},
    segmented(current, disabled, pick) { controls.push({ current, disabled, pick }); return { children: [] }; },
    row(cells) { rows.push(cells); return { cells: cells.map(() => ({ append() {} })) }; },
    element: () => ({}),
    $(id) {
      if (!elements.has(id)) elements.set(id, {
        value: id === 'bots-status' ? 'ghost' : '', replaceChildren() {}, append() {},
        previousElementSibling: { querySelector: () => ({}) },
      });
      return elements.get(id);
    },
    act: (done, request) => request(),
    api: (method, path, body) => writes.push({ ...body }),
  });
  vm.runInContext(between('function showBots(', '// Three buttons, one per bot tier'), context);
  context.showBots(context.lastState);
  assert.equal(elements.has('ghost-bulk'), false);
  assert.equal(rows.length, 1);
  assert.equal(rows[0][4], '4, 7');
  assert.equal(controls.length, 2);
  assert.ok(controls.slice(1).every(control => !control.disabled && control.current === 'regular'));
  context.botsData = data('B');
  controls[0].pick('advanced');
  controls[1].pick('beginner');
  assert.deepEqual(writes, [
    { roomId: 'A', matchId: 'match-A', difficulty: 'advanced' },
    { roomId: 'A', matchId: 'match-A', difficulty: 'beginner', playerId: 10 },
  ]);
  context.botsData = displayed;
  elements.get('bots-status').value = 'all';
  controls.length = 0;
  context.showBots(context.lastState);
  assert.deepEqual(controls.slice(1).map(control => control.disabled), [false, false, true]);
  displayed.phase = 'finished';
  controls.length = 0;
  context.showBots(context.lastState);
  assert.ok(controls.every(control => control.disabled));
});

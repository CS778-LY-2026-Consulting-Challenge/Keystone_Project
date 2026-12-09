import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import vm from 'node:vm';
import { COLLAPSE_WARNING_MS, COLLAPSE_WAVE_COUNT, MAX_BOTS, MIN_GHOST_BOMB_COOLDOWN_MS } from '../src/game.js';

const html = readFileSync(new URL('../src/admin-page/index.html', import.meta.url), 'utf8');
const source = readFileSync(new URL('../src/admin-page/admin-page.js', import.meta.url), 'utf8');
const between = (start, end) => source.slice(source.indexOf(start), source.indexOf(end));

test('the admin settings form exposes ghost, bot fill and collapse controls with server bounds', () => {
  for (const [id, minMs] of [
    ['ghost-cooldown', MIN_GHOST_BOMB_COOLDOWN_MS],
    ['collapse-start', COLLAPSE_WARNING_MS],
    ['collapse-interval', COLLAPSE_WARNING_MS],
  ]) {
    const field = html.match(new RegExp(`<input id="${id}"[^>]*>`))?.[0];
    assert.ok(field, `expected #${id} input`);
    const seconds = Number(field.match(/\bmin="([^"]+)"/)?.[1]);
    assert.equal(seconds * 1000, minMs);
  }

  const botFill = html.match(/<input id="bot-fill-enabled"[^>]*>/)?.[0];
  assert.ok(botFill && botFill.includes('type="checkbox"'));
  const maxBots = html.match(/<input id="max-bots"[^>]*>/)?.[0];
  assert.ok(maxBots);
  assert.equal(Number(maxBots.match(/\bmin="([^"]+)"/)?.[1]), 0);
  assert.equal(Number(maxBots.match(/\bmax="([^"]+)"/)?.[1]), MAX_BOTS);
});

const settingsScript = between('function editableSettings(', 'function showEvents(')
  + between('function formatDuration(', 'function formatCountdown(');

function settingsHarness(initial, { matchDurationMs = 300_000, api } = {}) {
  const writes = [];
  const toasts = [];
  let pending;
  const makeControl = () => ({
    checked: false,
    value: '',
    textContent: '',
    className: '',
    classes: new Set(),
    classList: {
      toggle(name, on) {
        if (on) this.target.classes.add(name);
        else this.target.classes.delete(name);
      },
    },
  });
  const elements = new Map();
  for (const id of ['ghosts-enabled', 'ghost-cooldown', 'bot-fill-enabled', 'max-bots',
    'collapse-start', 'collapse-interval', 'collapse-summary']) {
    const control = makeControl();
    control.classList.target = control;
    elements.set(id, control);
  }
  const context = vm.createContext({
    COLLAPSE_WARNING_MS,
    COLLAPSE_WAVE_COUNT,
    session: 1,
    lastState: { nextMatchSettings: { matchDurationMs } },
    shownSettings: null,
    lastSettingValues: null,
    editedSettings: new Set(),
    inFlightSettings: Object.create(null),
    settingEditSeq: Object.create(null),
    $(id) { return elements.get(id); },
    t: (key, ...args) => args.length ? `${key}:${args.join(',')}` : key,
    toast(text, isError) { toasts.push({ text, isError }); },
    act: (done, request) => { pending = request(); return pending; },
    api: api ?? (async (method, path, body) => { writes.push({ method, path, body: { ...body } }); }),
  });
  vm.runInContext(settingsScript, context);
  context.fillSettingsForm(initial);
  return { context, elements, writes, toasts, getPending: () => pending };
}

test('the admin settings form sends only changed bot fill fields and preserves local drafts on poll', async () => {
  const defaults = {
    ghostsEnabled: false,
    ghostBombCooldownMs: 5000,
    botFillEnabled: true,
    maxBots: 0,
    collapseStartMs: 60_000,
    collapseIntervalMs: 15_000,
  };
  const { context, elements, writes, getPending } = settingsHarness(defaults);
  assert.equal(elements.get('bot-fill-enabled').checked, true);
  assert.equal(elements.get('max-bots').value, 0);
  assert.equal(elements.get('max-bots').classes.has('changed'), false);

  // An unrelated server update on poll refreshes that field without discarding an unsaved local edit.
  elements.get('max-bots').value = '7';
  context.markChanged();
  context.syncSettingsForm({ ...defaults, ghostsEnabled: true });
  assert.equal(elements.get('ghosts-enabled').checked, true);
  assert.equal(elements.get('ghosts-enabled').classes.has('changed'), false);
  assert.equal(elements.get('max-bots').value, '7');
  assert.equal(elements.get('max-bots').classes.has('changed'), true);

  elements.get('bot-fill-enabled').checked = false;
  elements.get('max-bots').value = '15';
  context.markChanged();
  assert.equal(elements.get('bot-fill-enabled').classes.has('changed'), true);
  assert.equal(elements.get('max-bots').classes.has('changed'), true);
  assert.equal(elements.get('ghosts-enabled').classes.has('changed'), false);

  context.saveSettings({ preventDefault() {} });
  await getPending();
  assert.deepEqual(writes, [{ method: 'POST', path: '/admin/api/config', body: { botFillEnabled: false, maxBots: 15 } }]);
});

test('the settings form previews, validates and saves collapse schedule changes', async () => {
  const defaults = {
    ghostsEnabled: false,
    ghostBombCooldownMs: 5_000,
    botFillEnabled: true,
    maxBots: 98,
    collapseStartMs: 60_000,
    collapseIntervalMs: 15_000,
  };
  const { context, elements, writes, toasts, getPending } = settingsHarness(defaults);
  assert.equal(elements.get('collapse-start').value, 60);
  assert.equal(elements.get('collapse-interval').value, 15);
  assert.equal(elements.get('collapse-summary').textContent, 'collapseSummary:9,2:55,3:00,5:00');
  assert.equal(elements.get('collapse-summary').className, 'form-note muted');

  // Schedule extending beyond matchDurationMs shows an error note and blocks submit.
  elements.get('collapse-start').value = '180';
  elements.get('collapse-interval').value = '20';
  context.markChanged();
  assert.equal(elements.get('collapse-summary').textContent, 'collapseExceedsMatch:5:40,5:00');
  assert.equal(elements.get('collapse-summary').className, 'form-note bad');
  context.saveSettings({ preventDefault() {} });
  assert.equal(writes.length, 0);
  assert.deepEqual(toasts, [{ text: 'collapseExceedsMatch:5:40,5:00', isError: true }]);

  // Fractional millisecond overflow preserves sub-second precision so both times remain distinct.
  elements.get('collapse-start').value = '220.001';
  elements.get('collapse-interval').value = '10';
  context.markChanged();
  assert.equal(elements.get('collapse-summary').textContent, 'collapseExceedsMatch:5:00.001,5:00');
  assert.equal(elements.get('collapse-summary').className, 'form-note bad');
  context.saveSettings({ preventDefault() {} });
  assert.equal(writes.length, 0);
  assert.deepEqual(toasts.at(-1), { text: 'collapseExceedsMatch:5:00.001,5:00', isError: true });

  // An unrelated server poll update preserves the user's collapse draft.
  elements.get('collapse-start').value = '45';
  elements.get('collapse-interval').value = '12.5';
  context.markChanged();
  context.syncSettingsForm({ ...defaults, botFillEnabled: false });
  assert.equal(elements.get('bot-fill-enabled').checked, false);
  assert.equal(elements.get('collapse-start').value, '45');
  assert.equal(elements.get('collapse-start').classes.has('changed'), true);
  assert.equal(elements.get('collapse-interval').classes.has('changed'), true);
  assert.equal(elements.get('ghost-cooldown').classes.has('changed'), false);
  assert.equal(elements.get('collapse-summary').textContent, 'collapseSummary:9,2:20,2:25,5:00');

  context.saveSettings({ preventDefault() {} });
  await getPending();
  assert.deepEqual(writes, [{
    method: 'POST',
    path: '/admin/api/config',
    body: { collapseStartMs: 45_000, collapseIntervalMs: 12_500 },
  }]);
});

test('a delayed settings save reconciles the response without discarding newer edits', async () => {
  const defaults = {
    ghostsEnabled: false,
    ghostBombCooldownMs: 5_000,
    botFillEnabled: true,
    maxBots: 98,
    collapseStartMs: 60_000,
    collapseIntervalMs: 10_000,
  };
  let release;
  const reply = new Promise(resolve => { release = resolve; });
  const { context, elements, getPending } = settingsHarness(defaults, {
    api: async () => reply,
  });

  // Save First collapse = 35 s, then edit Time between collapses = 12 s while the request is in flight.
  elements.get('collapse-start').value = '35';
  context.markChanged();
  context.saveSettings({ preventDefault() {} });
  elements.get('collapse-interval').value = '12';
  context.markChanged();

  const savedSettings = { ...defaults, matchDurationMs: 300_000, collapseStartMs: 35_000 };
  release({ json: async () => ({ nextMatchSettings: savedSettings }) });
  await getPending();

  // The saved field settles, the newer interval draft survives, and a subsequent poll keeps it intact.
  assert.equal(elements.get('collapse-start').value, 35);
  assert.equal(elements.get('collapse-start').classes.has('changed'), false);
  assert.equal(elements.get('collapse-interval').value, '12');
  assert.equal(elements.get('collapse-interval').classes.has('changed'), true);

  context.syncSettingsForm(context.editableSettings(savedSettings));
  assert.equal(elements.get('collapse-interval').value, '12');
  assert.equal(elements.get('collapse-interval').classes.has('changed'), true);

  // Editing the submitted field itself (even back to the old server value) while saving is also preserved,
  // including when a background poll sees the saved server state before the POST response resolves.
  let releaseSecond;
  const secondReply = new Promise(resolve => { releaseSecond = resolve; });
  const baseline = { ...defaults, collapseStartMs: 35_000 };
  const savedForty = { ...baseline, matchDurationMs: 300_000, collapseStartMs: 40_000 };
  const second = settingsHarness(baseline, { api: async () => secondReply });
  second.elements.get('collapse-start').value = '40';
  second.context.markChanged();
  second.context.saveSettings({ preventDefault() {} });

  // Revert back to 35 s while the POST (for 40 s) is still pending.
  second.elements.get('collapse-start').value = '35';
  second.context.markChanged();

  // A poll returns the server's saved 40 s before the POST response resolves.
  second.context.syncSettingsForm(second.context.editableSettings(savedForty));
  assert.equal(second.elements.get('collapse-start').value, '35');
  assert.equal(second.elements.get('collapse-start').classes.has('changed'), true);

  // Resolving the delayed POST response and a subsequent poll still keep the 35 s draft.
  releaseSecond({ json: async () => ({ nextMatchSettings: savedForty }) });
  await second.getPending();
  assert.equal(second.elements.get('collapse-start').value, '35');
  assert.equal(second.elements.get('collapse-start').classes.has('changed'), true);

  second.context.syncSettingsForm(second.context.editableSettings(savedForty));
  assert.equal(second.elements.get('collapse-start').value, '35');
  assert.equal(second.elements.get('collapse-start').classes.has('changed'), true);
});

test('the zero-bot mix preview wording fits both disabled fill and a zero cap', () => {
  const stringsCode = between('const STRINGS = {', 'const $ =');
  const context = vm.createContext({});
  vm.runInContext(`${stringsCode}\nglobalThis.STRINGS = STRINGS;`, context);
  assert.equal(context.STRINGS.en.mixPreview(0, ''), 'No bots will be added');
  assert.equal(context.STRINGS.en.mixPreview(1, 'Beginner 1'), 'With 1 bot: Beginner 1');
  assert.equal(context.STRINGS.zh.mixPreview(0, ''), '不会添加机器人');
});

test('bot tabs disable live controls and preview zero bots when a match has no bots', () => {
  const elements = new Map();
  const makeElement = () => ({
    value: '', checked: false, hidden: false, disabled: false, textContent: '', className: '',
    dataset: { language: 'en' }, children: [],
    replaceChildren(...items) { this.children = items; },
    append(...items) { this.children.push(...items); },
    querySelectorAll: () => [makeElement(), makeElement()],
    previousElementSibling: { querySelector: () => ({ textContent: '' }) },
  });
  const segmentedCalls = [];
  const previewCalls = [];
  const roomA = { roomId: 'A', matchId: 'match-A', inviteCode: 'ROOM01', phase: 'playing' };
  const botsCode = between('function showBots(', '// Three buttons, one per bot tier')
    + between('function showMix(', 'function fillMixNext(')
    + between('function updateMixNext(', 'function applyMixNow(');
  const context = vm.createContext({
    BOT_TIERS: ['beginner', 'regular', 'advanced'],
    language: 'en',
    botsRoomId: 'A',
    botsData: { ...roomA, bots: [] },
    botTierFilter: 'all',
    mixNowFilledFor: null,
    shownMix: null,
    lastState: { rooms: [roomA], nextMatchSettings: { botFillEnabled: false, maxBots: 20, botMix: null } },
    document: { querySelector: () => ({ checked: true }) },
    setOptions() {},
    buildMixRows() {},
    writeMix() {},
    fillMixNext() {},
    updateMixNow() {},
    readMix: () => ({ beginner: 50, regular: 40, advanced: 10 }),
    mixTotal: mix => Object.values(mix).reduce((a, b) => a + b, 0),
    mixText: () => 'preview',
    countsFromPercent: (count) => ({ beginner: count, regular: 0, advanced: 0 }),
    tallyBots: () => ({ beginner: 0, regular: 0, advanced: 0 }),
    segmented(current, disabled) { segmentedCalls.push({ current, disabled }); return { children: [] }; },
    element: (tag, className, text) => ({ tag, className, text }),
    emptyRow: (cols, text) => ({ cols, text }),
    t(key, ...args) {
      if (key === 'mixPreview') previewCalls.push(args);
      return key;
    },
    $(id) {
      if (!elements.has(id)) elements.set(id, makeElement());
      return elements.get(id);
    },
  });
  vm.runInContext(botsCode, context);

  context.showBots(context.lastState);
  assert.deepEqual(segmentedCalls, [{ current: undefined, disabled: true }]);
  assert.equal(elements.get('bot-rows').children[0].text, 'noBotsInMatch');

  context.showMix(context.lastState);
  assert.equal(elements.get('mix-now-help').textContent, 'noBotsInMatch');
  assert.equal(previewCalls.at(-1)[0], 0);

  context.lastState.nextMatchSettings.botFillEnabled = true;
  context.updateMixNext();
  assert.equal(previewCalls.at(-1)[0], 20);
});

// Run the real download handler while controlling when the response body arrives.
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

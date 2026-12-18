import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import vm from 'node:vm';
import { COLLAPSE_WARNING_MS, COLLAPSE_WAVE_COUNT, MAX_BOTS, MIN_GHOST_BOMB_COOLDOWN_MS } from '../src/game.js';
import { DEFAULT_MOVEMENT } from '../src/free-movement.js';
import { DEFAULT_ENABLED_POWER_UPS, POWER_UP_WEIGHTS, POWER_UPS, RARE_POWER_UPS } from '../src/power-ups.js';

const html = readFileSync(new URL('../src/admin-page/index.html', import.meta.url), 'utf8');
const source = readFileSync(new URL('../src/admin-page/admin-page.js', import.meta.url), 'utf8');
const between = (start, end) => source.slice(source.indexOf(start), source.indexOf(end));

test('the admin settings form exposes ghost, bot fill and collapse controls with server bounds', () => {
  for (const [id, minMs] of [
    ['ghost-cooldown', MIN_GHOST_BOMB_COOLDOWN_MS],
    ['collapse-interval', COLLAPSE_WARNING_MS],
  ]) {
    const field = html.match(new RegExp(`<input id="${id}"[^>]*>`))?.[0];
    assert.ok(field, `expected #${id} input`);
    const seconds = Number(field.match(/\bmin="([^"]+)"/)?.[1]);
    assert.equal(seconds * 1000, minMs);
  }

  assert.match(html, /<input id="collapse-minutes"[^>]*min="0" step="1" required>/);
  assert.match(html, /<input id="collapse-seconds"[^>]*min="0" max="59.999" step="0.001" required>/);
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
    hidden: false,
    open: false,
    dataset: {},
    children: [],
    replaceChildren(...items) { this.children = items; },
    classes: new Set(),
    classList: {
      toggle(name, on) {
        if (on) this.target.classes.add(name);
        else this.target.classes.delete(name);
      },
    },
  });
  const elements = new Map();
  for (const id of ['movement-free', 'hurt-radius', 'collider-radius', 'nudge-reach',
    'ghosts-enabled', 'ghost-cooldown', 'bot-fill-enabled', 'max-bots',
    'collapse-minutes', 'collapse-seconds', 'collapse-interval', 'collapse-summary', 'collapse-waves', 'collapse-preview']) {
    const control = makeControl();
    control.classList.target = control;
    elements.set(id, control);
  }
  const context = vm.createContext({
    COLLAPSE_WARNING_MS,
    COLLAPSE_WAVE_COUNT,
    session: 1,
    lastState: {
      nextMatchSettings: { matchDurationMs },
      collapseWaveOffsets: Array.from({ length: COLLAPSE_WAVE_COUNT }, (_, i) => i),
    },
    row: cells => [...cells],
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

function waveRows(elements) {
  return elements.get('collapse-waves').children;
}

function assertWaveSchedule(elements, { startMs, intervalMs, durationMs, offsets }) {
  const slots = offsets ?? Array.from({ length: COLLAPSE_WAVE_COUNT }, (_, i) => i);
  const rows = waveRows(elements);
  assert.equal(elements.get('collapse-preview').hidden, slots.length === 0);
  assert.equal(rows.length, slots.length);
  for (const [index, offset] of slots.entries()) {
    const atMs = startMs + offset * intervalMs;
    assert.deepEqual(rows[index], [
      index + 1,
      contextFormat(atMs - COLLAPSE_WARNING_MS),
      contextFormat(atMs),
      contextFormat(durationMs - atMs),
    ]);
  }
}

// Mirror formatPreciseDuration so the harness can assert the exact table cells.
function contextFormat(ms) {
  const totalMs = Math.max(0, Math.round(ms));
  const wholeSeconds = Math.floor(totalMs / 1000);
  const remainderMs = totalMs % 1000;
  const s = Math.max(0, wholeSeconds);
  const h = Math.floor(s / 3600);
  const rest = `${Math.floor(s / 60) % 60}:${String(s % 60).padStart(2, '0')}`;
  const base = h > 0 ? `${h}:${rest.padStart(5, '0')}` : rest;
  if (remainderMs === 0) return base;
  return `${base}.${String(remainderMs).padStart(3, '0').replace(/0+$/, '')}`;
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
  assert.equal(elements.get('collapse-minutes').value, 1);
  assert.equal(elements.get('collapse-seconds').value, 0);
  assert.equal(elements.get('collapse-interval').value, 15);
  assert.equal(elements.get('collapse-summary').textContent, 'collapseSummary:9,2:55,3:00,5:00');
  assert.equal(elements.get('collapse-summary').className, 'form-note muted');
  assertWaveSchedule(elements, { startMs: 60_000, intervalMs: 15_000, durationMs: 300_000 });

  // Schedule extending beyond matchDurationMs shows an error note, hides the table and blocks submit.
  elements.get('collapse-minutes').value = '3';
  elements.get('collapse-interval').value = '20';
  context.markChanged();
  assert.equal(elements.get('collapse-summary').textContent, 'collapseExceedsMatch:5:40,5:00');
  assert.equal(elements.get('collapse-summary').className, 'form-note bad');
  assert.equal(elements.get('collapse-preview').hidden, true);
  assert.equal(waveRows(elements).length, 0);
  context.saveSettings({ preventDefault() {} });
  assert.equal(writes.length, 0);
  assert.deepEqual(toasts, [{ text: 'collapseExceedsMatch:5:40,5:00', isError: true }]);

  // Fractional millisecond overflow preserves sub-second precision so both times remain distinct.
  elements.get('collapse-seconds').value = '40.001';
  elements.get('collapse-interval').value = '10';
  context.markChanged();
  assert.equal(elements.get('collapse-summary').textContent, 'collapseExceedsMatch:5:00.001,5:00');
  assert.equal(elements.get('collapse-summary').className, 'form-note bad');
  context.saveSettings({ preventDefault() {} });
  assert.equal(writes.length, 0);
  assert.deepEqual(toasts.at(-1), { text: 'collapseExceedsMatch:5:00.001,5:00', isError: true });

  // An unrelated server poll update preserves the user's collapse draft.
  elements.get('collapse-minutes').value = '0';
  elements.get('collapse-seconds').value = '45';
  elements.get('collapse-interval').value = '12.5';
  context.markChanged();
  context.syncSettingsForm({ ...defaults, botFillEnabled: false });
  assert.equal(elements.get('bot-fill-enabled').checked, false);
  assert.equal(elements.get('collapse-seconds').value, '45');
  assert.equal(elements.get('collapse-seconds').classes.has('changed'), true);
  assert.equal(elements.get('collapse-interval').classes.has('changed'), true);
  assert.equal(elements.get('ghost-cooldown').classes.has('changed'), false);
  assert.equal(elements.get('collapse-summary').textContent, 'collapseSummary:9,2:20,2:25,5:00');
  assertWaveSchedule(elements, { startMs: 45_000, intervalMs: 12_500, durationMs: 300_000 });

  context.saveSettings({ preventDefault() {} });
  await getPending();
  assert.deepEqual(writes, [{
    method: 'POST',
    path: '/admin/api/config',
    body: { collapseStartMs: 45_000, collapseIntervalMs: 12_500 },
  }]);
});

test('the collapse preview follows map offsets, avoids redrawing identical rows and clears when empty', () => {
  const defaults = {
    ghostsEnabled: false,
    ghostBombCooldownMs: 5_000,
    botFillEnabled: true,
    maxBots: 98,
    collapseStartMs: 60_000,
    collapseIntervalMs: 15_000,
  };
  const { context, elements } = settingsHarness(defaults);
  const body = elements.get('collapse-waves');
  const preview = elements.get('collapse-preview');
  assertWaveSchedule(elements, { startMs: 60_000, intervalMs: 15_000, durationMs: 300_000 });
  const firstRows = body.children;
  const firstKey = body.dataset.schedule;

  // An unchanged poll must keep the same row objects so an open details panel does not jump.
  context.syncSettingsForm(defaults);
  assert.equal(body.dataset.schedule, firstKey);
  assert.equal(body.children, firstRows);

  // A small map may skip timing slots whose inset did not grow. Preview those offsets only.
  context.lastState.collapseWaveOffsets = [0, 2, 5, 8];
  elements.get('collapse-minutes').value = '1';
  elements.get('collapse-seconds').value = '30';
  elements.get('collapse-interval').value = '20';
  context.markChanged();
  assert.equal(elements.get('collapse-summary').textContent, 'collapseSummary:4,4:05,4:10,5:00');
  assertWaveSchedule(elements, {
    startMs: 90_000, intervalMs: 20_000, durationMs: 300_000, offsets: [0, 2, 5, 8],
  });
  assert.deepEqual(body.children[0], [1, '1:25', '1:30', '3:30']);
  assert.deepEqual(body.children.at(-1), [4, '4:05', '4:10', '0:50']);

  // Older servers without offsets still show all nine configured slots.
  delete context.lastState.collapseWaveOffsets;
  context.markChanged();
  assertWaveSchedule(elements, { startMs: 90_000, intervalMs: 20_000, durationMs: 300_000 });

  // Invalid drafts hide the table. Clearing the preview closes an open panel without a redraw loop.
  preview.open = true;
  elements.get('collapse-minutes').value = '4';
  context.markChanged();
  assert.equal(preview.hidden, true);
  assert.equal(body.children.length, 0);
  assert.equal(body.dataset.schedule, '[]');
  context.renderWaveTable([]);
  preview.open = false;
  assert.equal(preview.hidden, true);
  assert.equal(preview.open, false);
  assert.equal(body.children.length, 0);
  assert.equal(body.dataset.schedule, '[]');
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
  elements.get('collapse-minutes').value = '0';
  elements.get('collapse-seconds').value = '35';
  context.markChanged();
  context.saveSettings({ preventDefault() {} });
  elements.get('collapse-interval').value = '12';
  context.markChanged();

  const savedSettings = { ...defaults, matchDurationMs: 300_000, collapseStartMs: 35_000 };
  release({ json: async () => ({ nextMatchSettings: savedSettings }) });
  await getPending();

  // The saved field settles, the newer interval draft survives, and a subsequent poll keeps it intact.
  assert.equal(elements.get('collapse-seconds').value, 35);
  assert.equal(elements.get('collapse-seconds').classes.has('changed'), false);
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
  second.elements.get('collapse-seconds').value = '40';
  second.context.markChanged();
  second.context.saveSettings({ preventDefault() {} });

  // Revert back to 35 s while the POST (for 40 s) is still pending.
  second.elements.get('collapse-seconds').value = '35';
  second.context.markChanged();

  // A poll returns the server's saved 40 s before the POST response resolves.
  second.context.syncSettingsForm(second.context.editableSettings(savedForty));
  assert.equal(second.elements.get('collapse-seconds').value, '35');
  assert.equal(second.elements.get('collapse-seconds').classes.has('changed'), true);

  // Resolving the delayed POST response and a subsequent poll still keep the 35 s draft.
  releaseSecond({ json: async () => ({ nextMatchSettings: savedForty }) });
  await second.getPending();
  assert.equal(second.elements.get('collapse-seconds').value, '35');
  assert.equal(second.elements.get('collapse-seconds').classes.has('changed'), true);

  second.context.syncSettingsForm(second.context.editableSettings(savedForty));
  assert.equal(second.elements.get('collapse-seconds').value, '35');
  assert.equal(second.elements.get('collapse-seconds').classes.has('changed'), true);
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

test('admin power-ups tab and specs match server power-up definitions and translations', () => {
  assert.match(html, /role="tab"[^>]*data-view="powerups"/);
  for (const id of ['powerups-form', 'powerups-help', 'powerups-list', 'powerups-count', 'powerups-enable-all',
    'powerups-disable-all', 'powerups-save', 'powerups-revert', 'powerups-note', 'powerups-room', 'powerups-rows']) {
    assert.match(html, new RegExp(`id="${id}"`), `expected #${id}`);
  }
  assert.match(html, /data-i18n="powerUpDropShareCol"/);

  const specsAndStrings = between('const POWER_UP_SPECS = [', '// Tick time and CPU')
    + between('const STRINGS = {', 'const $ =');
  const context = vm.createContext({});
  vm.runInContext(`${specsAndStrings}\nglobalThis.POWER_UP_SPECS = POWER_UP_SPECS;\nglobalThis.STRINGS = STRINGS;`, context);

  const expected = Object.entries(POWER_UPS).map(([tile, key]) => ({
    key,
    tile,
    weight: POWER_UP_WEIGHTS[tile],
    rare: RARE_POWER_UPS.includes(tile),
  }));
  assert.deepEqual(Array.from(context.POWER_UP_SPECS, spec => ({ ...spec })), expected);
  for (const lang of ['en', 'zh']) {
    for (const { key } of expected) {
      assert.equal(typeof context.STRINGS[lang][`powerUp.${key}`], 'string', `missing ${lang} powerUp.${key}`);
      assert.equal(typeof context.STRINGS[lang][`powerUpDesc.${key}`], 'string', `missing ${lang} powerUpDesc.${key}`);
    }
  }
});

const powerUpsScript = between('const POWER_UP_SPECS = [', '// Tick time and CPU')
  + between('function editablePowerUps(', '// The form edits ghost')
  + between('function formatSetting(', '// --- Sign-in');

function powerUpsHarness(initial, { api, language = 'en', powerUpShare = 0.8 } = {}) {
  const writes = [];
  let pending;
  const makeControl = () => {
    const control = {
      checked: false,
      disabled: false,
      textContent: '',
      title: '',
      className: '',
      classes: new Set(),
      classList: {
        toggle(name, on) {
          if (on) control.classes.add(name);
          else control.classes.delete(name);
        },
      },
    };
    return control;
  };
  const elements = new Map();
  for (const id of ['powerups-help', 'powerups-count', 'powerups-enable-all', 'powerups-disable-all', 'powerups-save', 'powerups-note']) {
    elements.set(id, makeControl());
  }
  for (const key of Object.values(POWER_UPS)) {
    elements.set(`powerup-${key}`, makeControl());
    elements.set(`powerup-row-${key}`, makeControl());
    elements.set(`powerup-share-${key}`, makeControl());
  }
  const stringsCode = between('const STRINGS = {', 'const $ =');
  const context = vm.createContext({
    BOT_TIERS: ['beginner', 'regular', 'advanced'],
    language,
    session: 1,
    lastState: { nextMatchSettings: { powerUpShare } },
    shownPowerUps: null,
    lastPowerUpValues: null,
    editedPowerUps: new Set(),
    inFlightPowerUps: Object.create(null),
    powerUpEditSeq: Object.create(null),
    powerUpSavesInFlight: 0,
    $(id) { return elements.get(id); },
    act: (done, request) => { pending = request(); return pending; },
    api: api ?? (async (method, path, body) => { writes.push({ method, path, body: structuredClone(body) }); }),
    formatDuration: ms => `${ms}`,
  });
  vm.runInContext(
    `${stringsCode}\nfunction t(key, ...values) { const text = STRINGS[language][key] ?? STRINGS.en[key] ?? key; return typeof text === 'function' ? text(...values) : text; }\n${powerUpsScript}`,
    context,
  );
  context.fillPowerUpsForm(initial);
  return { context, elements, writes, getPending: () => pending };
}

test('the admin power-ups form calculates live shares, sends only changed toggles and preserves drafts', async () => {
  const defaults = { ...DEFAULT_ENABLED_POWER_UPS, throwGlove: true };
  const { context, elements, writes, getPending } = powerUpsHarness(defaults);

  assert.equal(elements.get('powerups-count').textContent, '12 / 12 on');
  assert.equal(elements.get('powerups-enable-all').disabled, true);
  assert.equal(elements.get('powerups-disable-all').disabled, false);
  assert.equal(elements.get('powerups-save').disabled, false);
  assert.match(elements.get('powerups-help').textContent, /80% drop chance/);
  assert.equal(elements.get('powerup-share-bomb').textContent, '18.5%');
  assert.equal(elements.get('powerup-share-bomb').title, '18.5% of actual power-up drops');
  assert.equal(elements.get('powerup-share-fastFuse').textContent, '6.2%');
  assert.equal(elements.get('powerup-share-skull').textContent, '4.6%');
  assert.equal(elements.get('powerup-share-remote').textContent, '3.1%');
  assert.equal(elements.get('powerups-note').textContent, '');

  // Unrelated server poll updates do not clobber a local draft toggle.
  elements.get('powerup-remote').checked = false;
  context.markPowerUpsChanged();
  assert.equal(elements.get('powerup-remote').classes.has('changed'), true);
  assert.equal(elements.get('powerup-row-remote').classes.has('off'), true);
  assert.equal(elements.get('powerup-share-remote').textContent, '–');
  assert.equal(elements.get('powerup-share-remote').title, '');
  context.syncPowerUpsForm({ ...defaults, pierce: false });
  assert.equal(elements.get('powerup-pierce').checked, false);
  assert.equal(elements.get('powerup-pierce').classes.has('changed'), false);
  assert.equal(elements.get('powerup-remote').checked, false);
  assert.equal(elements.get('powerup-remote').classes.has('changed'), true);

  // Saving sends only the locally edited key inside enabledPowerUps.
  context.savePowerUps({ preventDefault() {} });
  await getPending();
  assert.deepEqual(writes, [{ method: 'POST', path: '/admin/api/config', body: { enabledPowerUps: { remote: false } } }]);

  // Disable all updates shares to '–', enables the "Enable all" button and shows the all-off warning note.
  context.setAllPowerUps(false);
  assert.equal(elements.get('powerups-count').textContent, '0 / 12 on');
  assert.equal(elements.get('powerups-enable-all').disabled, false);
  assert.equal(elements.get('powerups-disable-all').disabled, true);
  assert.equal(elements.get('powerup-share-bomb').textContent, '–');
  assert.equal(elements.get('powerups-note').className, 'form-note warn');
  assert.ok(elements.get('powerups-note').textContent.length > 0);

  // Enabling only bomb and range splits their equal weights 50% / 50%.
  elements.get('powerup-bomb').checked = true;
  elements.get('powerup-range').checked = true;
  context.markPowerUpsChanged();
  assert.equal(elements.get('powerup-share-bomb').textContent, '50%');
  assert.equal(elements.get('powerup-share-range').textContent, '50%');
  assert.equal(elements.get('powerups-note').textContent, '');
});

test('the admin power-ups panel reflects server POWER_UP_SHARE including 0%', () => {
  const defaults = { ...DEFAULT_ENABLED_POWER_UPS, throwGlove: true };
  const zero = powerUpsHarness(defaults, { powerUpShare: 0 });
  assert.match(zero.elements.get('powerups-help').textContent, /0%/);
  assert.equal(zero.elements.get('powerups-note').className, 'form-note warn');
  assert.match(zero.elements.get('powerups-note').textContent, /POWER_UP_SHARE is 0%/);

  const custom = powerUpsHarness(defaults, { powerUpShare: 0.25 });
  assert.match(custom.elements.get('powerups-help').textContent, /25% drop chance/);
  assert.equal(custom.elements.get('powerups-note').textContent, '');
});

test('power-ups Save stays disabled while pending, preserves edits and submits the follow-up save cleanly', async () => {
  const defaults = { ...DEFAULT_ENABLED_POWER_UPS, throwGlove: true };
  const allOff = Object.fromEntries(Object.values(POWER_UPS).map(kind => [kind, false]));
  const writes = [];
  const releases = [];
  const { context, elements, getPending } = powerUpsHarness(defaults, {
    api: (method, path, body) => {
      writes.push({ method, path, body: structuredClone(body) });
      return new Promise(resolve => { releases.push(resolve); });
    },
  });

  // Disable all and save; Save disables immediately while the POST is in flight.
  context.setAllPowerUps(false);
  context.savePowerUps({ preventDefault() {} });
  assert.equal(elements.get('powerups-save').disabled, true);
  assert.equal(writes.length, 1);
  assert.deepEqual(writes[0].body, { enabledPowerUps: allOff });

  // Re-enable all and attempt a second save while the first is still pending:
  // edits stay intact, Save stays disabled, and no stale second POST fires yet.
  context.setAllPowerUps(true);
  assert.equal(elements.get('powerups-save').disabled, true);
  context.savePowerUps({ preventDefault() {} });
  assert.equal(writes.length, 1);

  // Settle the first POST (server now has all items off): form preserves all-on draft,
  // marks items changed against the new server baseline, and re-enables Save.
  releases.shift()({ json: async () => ({ nextMatchSettings: { powerUpShare: 0.8, enabledPowerUps: allOff } }) });
  await getPending();
  assert.equal(elements.get('powerups-save').disabled, false);
  for (const key of Object.values(POWER_UPS)) {
    assert.equal(elements.get(`powerup-${key}`).checked, true);
    assert.equal(elements.get(`powerup-${key}`).classes.has('changed'), true);
  }

  // Saving now sends all items true against the settled all-off baseline.
  context.savePowerUps({ preventDefault() {} });
  assert.equal(elements.get('powerups-save').disabled, true);
  assert.equal(writes.length, 2);
  assert.deepEqual(writes[1].body, { enabledPowerUps: defaults });
  releases.shift()({ json: async () => ({ nextMatchSettings: { powerUpShare: 0.8, enabledPowerUps: defaults } }) });
  await getPending();
  assert.equal(elements.get('powerups-save').disabled, false);
  for (const key of Object.values(POWER_UPS)) {
    assert.equal(elements.get(`powerup-${key}`).classes.has('changed'), false);
  }
});

test('Settings compares free movement in both languages and omits the row for two grid matches', () => {
  const { context, elements } = powerUpsHarness(DEFAULT_ENABLED_POWER_UPS);
  const rows = [];
  elements.set('settings-room', {});
  elements.set('settings-rows', {
    replaceChildren() { rows.length = 0; },
    append(tr) { rows.push([...tr.values]); },
  });
  Object.assign(context, {
    settingsRoomId: null,
    syncSettingsForm() {},
    setOptions() {},
    row: values => ({ values, cells: [{}, {}, {}] }),
  });
  vm.runInContext(between('function showSettings(', 'function setSettingControl('), context);
  const compare = (settings, nextMatchSettings) => {
    context.showSettings({ rooms: [{ roomId: 'one', phase: 'playing', settings }], nextMatchSettings });
    return rows;
  };
  const free = { movement: DEFAULT_MOVEMENT };
  assert.deepEqual(compare({}, {}), []);
  assert.deepEqual(compare(free, {}), [
    ['Movement mode', 'Free · 144/tick · collider 90 · nudge 90 · move2 on · hurt radius 12', '–'],
  ]);
  context.language = 'zh';
  const movement = { ...DEFAULT_MOVEMENT, maxUnitsPerTick: 180, colliderRadius: 80, nudgeReach: 100, move2Fallback: false, hurtRadius: 0 };
  assert.deepEqual(compare({}, { movement }), [
    ['移动模式', '–', '自由移动 · 每刻 180 · 碰撞半径 80 · 转角辅助 100 · 备用方向关 · 受击半径 0'],
  ]);
});

test('the admin settings form edits hurtRadius, colliderRadius, nudgeReach and toggles grid mode', async () => {
  const { context, elements, writes, getPending } = settingsHarness({
    movementFree: true,
    hurtRadius: 12,
    colliderRadius: 90,
    nudgeReach: 90,
    ghostsEnabled: true,
    ghostBombCooldownMs: 5000,
    botFillEnabled: true,
    maxBots: 98,
    collapseStartMs: 60_000,
    collapseIntervalMs: 15_000,
  });
  elements.get('hurt-radius').value = '24';
  elements.get('collider-radius').value = '72';
  context.markChanged();
  assert.equal(elements.get('hurt-radius').classes.has('changed'), true);
  context.saveSettings({ preventDefault() {} });
  await getPending();
  assert.deepEqual(structuredClone(writes[0]), {
    method: 'POST',
    path: '/admin/api/config',
    body: {
      movement: {
        mode: 'free', maxUnitsPerTick: 144, colliderRadius: 72, nudgeReach: 90, move2Fallback: true, hurtRadius: 24,
      },
    },
  });
  elements.get('movement-free').checked = false;
  context.markChanged();
  assert.equal(elements.get('hurt-radius').disabled, true);
  context.saveSettings({ preventDefault() {} });
  await getPending();
  assert.deepEqual(writes[1].body, { movement: null });
});

test('formatSetting summarizes powerUpShare and enabledPowerUps cleanly in English and Chinese', () => {
  const en = powerUpsHarness({ ...DEFAULT_ENABLED_POWER_UPS }, { language: 'en' }).context;
  assert.equal(en.formatSetting('powerUpShare', 0.8), '80%');
  assert.equal(en.formatSetting('powerUpShare', 0), '0%');
  assert.equal(en.formatSetting('powerUpShare', 0.125), '12.5%');
  assert.equal(en.formatSetting('enabledPowerUps', DEFAULT_ENABLED_POWER_UPS), '11/12 · off: Throw Glove');
  assert.equal(en.formatSetting('enabledPowerUps', { ...DEFAULT_ENABLED_POWER_UPS, throwGlove: true }), 'All on (12/12)');
  const allOff = Object.fromEntries(Object.values(POWER_UPS).map(kind => [kind, false]));
  assert.equal(en.formatSetting('enabledPowerUps', allOff), 'All off (0/12)');
  assert.equal(
    en.formatSetting('enabledPowerUps', { ...DEFAULT_ENABLED_POWER_UPS, remote: false, fastFuse: false }),
    '9/12 · off: Remote, Throw Glove, Fast Fuse',
  );
  assert.equal(
    en.formatSetting('enabledPowerUps', { ...allOff, bomb: true, throwGlove: true }),
    '2/12 · on: Bomb, Throw Glove',
  );

  const zh = powerUpsHarness({ ...DEFAULT_ENABLED_POWER_UPS }, { language: 'zh' }).context;
  assert.equal(zh.formatSetting('enabledPowerUps', DEFAULT_ENABLED_POWER_UPS), '11/12 · 已关：投掷手套');
  assert.equal(zh.formatSetting('enabledPowerUps', { ...DEFAULT_ENABLED_POWER_UPS, throwGlove: true }), '全部开启（12/12）');
  assert.equal(zh.formatSetting('enabledPowerUps', allOff), '全部关闭（0/12）');
  assert.equal(
    zh.formatSetting('enabledPowerUps', { ...DEFAULT_ENABLED_POWER_UPS, remote: false, fastFuse: false }),
    '9/12 · 已关：遥控引爆、投掷手套、速爆引信',
  );
});

test('a room card marks the playtest room and its lobby waits for Start (#417)', () => {
  const stringsCode = between('const STRINGS = {', 'const $ =');
  const cardCode = between('function roomCard(', 'function showBots(');
  const node = (tag, className = '', text) => {
    const item = {
      tag, className, textContent: text, children: [],
      append(...items) { this.children.push(...items); },
      setAttribute() {}, addEventListener() {},
    };
    item.classList = { add: name => { item.className = `${item.className} ${name}`.trim(); } };
    return item;
  };
  const context = vm.createContext({
    language: 'en',
    element: node,
    document: { createElement: tag => node(tag) },
    formatDuration: ms => `${ms} ms`,
    formatCountdown: ms => (ms === null ? 'Waiting for players' : `Starts in ${ms} ms`),
    formatWinner: id => String(id),
    button: (text, disabled) => ({ tag: 'button', textContent: text, disabled, attributes: {}, setAttribute() {} }),
    command() {}, openMatchEvents() {},
  });
  vm.runInContext(`${stringsCode}\nglobalThis.STRINGS = STRINGS;\nfunction t(key, ...values) {
    const text = STRINGS[language][key] ?? STRINGS.en[key] ?? key;
    return typeof text === 'function' ? text(...values) : text;
  }\n${cardCode}`, context);
  const texts = item => [item.textContent, ...(item.children ?? []).flatMap(texts)].filter(text => text !== undefined);
  const lobby = { roomId: 'r1', inviteCode: 'PLAY01', phase: 'lobby', playtest: true, humans: 3, connected: 3, ready: 1,
    bots: 0, alive: 0, ghosts: 0, countdownMs: null };

  const card = context.roomCard(lobby);
  assert.match(card.className, /\bplaytest\b/);
  const head = card.children[0];
  assert.ok(head.children.some(item => item.className === 'badge playtest' && item.textContent === 'Playtest'));
  assert.ok(texts(card).includes('Waiting for admin'));
  const start = card.children.at(-1).children.find(item => item.textContent === 'Start');
  assert.equal(start.disabled, false, 'Start is available on the playtest lobby');

  const ordinary = context.roomCard({ ...lobby, playtest: undefined, inviteCode: 'ROOM01' });
  assert.doesNotMatch(ordinary.className, /playtest/);
  assert.ok(!texts(ordinary).includes('Playtest'));
  assert.ok(texts(ordinary).includes('Waiting for players'));

  context.language = 'zh';
  const zh = context.roomCard(lobby);
  assert.ok(texts(zh).includes('测试房') && texts(zh).includes('等待管理员开始'));
});

test('first collapse combines minutes and seconds and preserves precision across a poll', async () => {
  const defaults = { ghostsEnabled: false, ghostBombCooldownMs: 5000, botFillEnabled: true,
    maxBots: 98, collapseStartMs: 119999, collapseIntervalMs: 10000 };
  const { context, elements, writes, getPending } = settingsHarness(defaults);
  const minutes = elements.get('collapse-minutes'), seconds = elements.get('collapse-seconds');
  assert.deepEqual([minutes.value, seconds.value], [1, 59.999]);
  assert.equal(context.settingsFormValues().collapseStartMs, 119999);
  for (const [m, s] of [['', '5'], ['1', ''], ['-1', '30'], ['1.5', '0'], ['1', '60'], ['1', '-1'], ['0', '4.999']]) {
    minutes.value = m;
    seconds.value = s;
    context.markChanged();
    context.saveSettings({ preventDefault() {} });
    assert.equal(writes.length, 0);
    assert.equal(elements.get('collapse-summary').className, 'form-note bad');
  }
  minutes.value = '2';
  seconds.value = '15.125';
  context.markChanged();
  context.syncSettingsForm({ ...defaults, collapseStartMs: 60000 });
  assert.deepEqual([minutes.value, seconds.value], ['2', '15.125']);
  context.saveSettings({ preventDefault() {} });
  await getPending();
  assert.deepEqual(writes[0].body, { collapseStartMs: 135125 });
});

test('every admin tab and panel is a view the page can open', () => {
  const views = JSON.parse(source.match(/const VIEWS = (\[[^\]]*\]);/)[1].replaceAll("'", '"'));
  const named = [...html.matchAll(/data-view="([^"]+)"/g)].map(match => match[1]);
  assert.ok(named.includes('skills'));
  for (const view of named) assert.ok(views.includes(view), `VIEWS is missing ${view}`);
});

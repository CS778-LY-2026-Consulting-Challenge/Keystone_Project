import test from 'node:test';
import assert from 'node:assert/strict';
import { createTickScheduler, DEFAULT_MAX_CATCH_UP_TICKS } from '../src/tick-scheduler.js';
import { TICK_RATE } from '../src/game.js';

function createFakeTimerHarness(initialNow = 0) {
  let currentNow = initialNow;
  let nextId = 1;
  let pending = null;
  const cleared = [];

  return {
    get now() { return currentNow; },
    set now(value) { currentNow = value; },
    get pending() { return pending; },
    get cleared() { return cleared; },
    clock: () => currentNow,
    setTimer(fn, delay) {
      const id = nextId++;
      pending = { id, fn, delay, scheduledAt: currentNow };
      return id;
    },
    clearTimer(id) {
      cleared.push(id);
      if (pending?.id === id) pending = null;
    },
    fireAt(atMs) {
      assert.ok(pending, 'expected a scheduled timer');
      const { fn } = pending;
      pending = null;
      currentNow = atMs;
      fn();
    }
  };
}

test('scheduler compensates for Windows 15.625 ms timer quantization and tick work over a 210 s match', () => {
  const intervalMs = 1000 / TICK_RATE;
  const quantumMs = 15.625;
  const workMs = 8;
  const targetTicks = 4200; // 210 s at 20 Hz
  const harness = createFakeTimerHarness(0);
  let ticks = 0;

  const scheduler = createTickScheduler({
    intervalMs,
    now: harness.clock,
    setTimer: harness.setTimer,
    clearTimer: harness.clearTimer,
    onTick() {
      ticks++;
      harness.now += workMs;
    }
  });

  scheduler.start();
  while (ticks < targetTicks) {
    const requested = Math.max(1, harness.pending.delay);
    // Model Windows coarse timer resolution rounding sleeps up to the next 15.625 ms quantum.
    const actualSleep = Math.ceil(requested / quantumMs) * quantumMs;
    harness.fireAt(harness.now + actualSleep);
  }
  scheduler.stop();

  const expectedElapsedMs = targetTicks * intervalMs;
  const avgHz = (ticks * 1000) / harness.now;
  assert.ok(
    Math.abs(harness.now - expectedElapsedMs) <= quantumMs + workMs,
    `expected ~${expectedElapsedMs} ms, got ${harness.now} ms (${avgHz.toFixed(2)} Hz)`
  );
  assert.ok(avgHz > 19.99 && avgHz < 20.01, `expected ~20 Hz, got ${avgHz.toFixed(4)} Hz`);
});

test('scheduler does not run a tick early and reschedules for the remaining time', () => {
  const harness = createFakeTimerHarness(0);
  let ticks = 0;

  const scheduler = createTickScheduler({
    intervalMs: 50,
    now: harness.clock,
    setTimer: harness.setTimer,
    clearTimer: harness.clearTimer,
    onTick() { ticks++; }
  });

  scheduler.start();
  assert.equal(harness.pending.delay, 50);

  harness.fireAt(49.2);
  assert.equal(ticks, 0);
  assert.equal(harness.pending.delay, 1);

  harness.fireAt(50.2);
  assert.equal(ticks, 1);
  assert.equal(harness.pending.delay, 50);
  scheduler.stop();
});

test('scheduler catches up minor stalls within maxCatchUpTicks without permanent drift', () => {
  const harness = createFakeTimerHarness(0);
  let ticks = 0;

  const scheduler = createTickScheduler({
    intervalMs: 50,
    maxCatchUpTicks: 5,
    now: harness.clock,
    setTimer: harness.setTimer,
    clearTimer: harness.clearTimer,
    onTick() {
      ticks++;
      harness.now += 1;
    }
  });

  scheduler.start();
  // Fire 130 ms late (at 180 ms): ticks due at 50, 100, and 150 ms should all catch up.
  harness.fireAt(180);
  assert.equal(ticks, 3);
  assert.equal(harness.now, 183);
  assert.equal(harness.pending.delay, 17);

  harness.fireAt(200);
  assert.equal(ticks, 4);
  assert.equal(harness.pending.delay, 49);
  scheduler.stop();
});

test('scheduler caps catch-up after a severe stall and drops excess backlog to avoid a spiral of death', () => {
  const harness = createFakeTimerHarness(0);
  const maxCatchUpTicks = DEFAULT_MAX_CATCH_UP_TICKS;
  let ticks = 0;

  const scheduler = createTickScheduler({
    intervalMs: 50,
    maxCatchUpTicks,
    now: harness.clock,
    setTimer: harness.setTimer,
    clearTimer: harness.clearTimer,
    onTick() {
      ticks++;
      harness.now += 1;
    }
  });

  scheduler.start();
  // Simulate a 5-second stall (100 ticks behind).
  harness.fireAt(5050);
  assert.equal(ticks, maxCatchUpTicks, 'must run at most maxCatchUpTicks in a single wakeup');
  assert.equal(harness.pending.delay, 50, 'must reset pacing to one full interval instead of chaining zero-delay bursts');

  // The next wakeup resumes steady single-tick 20 Hz pacing.
  harness.fireAt(harness.now + harness.pending.delay);
  assert.equal(ticks, maxCatchUpTicks + 1);
  assert.equal(harness.pending.delay, 49);
  scheduler.stop();
});

test('scheduler yields to the event loop during slow ticks and sheds excess lag under sustained overload', () => {
  const harness = createFakeTimerHarness(0);
  let ticks = 0;
  let tickWorkMs = 60;

  const scheduler = createTickScheduler({
    intervalMs: 50,
    maxCatchUpTicks: 4,
    now: harness.clock,
    setTimer: harness.setTimer,
    clearTimer: harness.clearTimer,
    onTick() {
      ticks++;
      harness.now += tickWorkMs;
    }
  });

  scheduler.start();

  // Sustained overload: each tick takes 60 ms (> 50 ms). Each wakeup must run at most 1 tick
  // so I/O is never starved, and once lag reaches maxCatchUpTicks * intervalMs it resets.
  for (let i = 0; i < 25; i++) {
    const before = ticks;
    const stepDelay = harness.pending.delay;
    harness.fireAt(harness.now + Math.max(1, stepDelay));
    assert.equal(ticks - before, 1, 'slow ticks must yield back to the event loop after each tick');
  }

  // Once load clears, catch-up remains bounded (no huge backlog burst).
  tickWorkMs = 1;
  const ticksBeforeRecovery = ticks;
  harness.fireAt(harness.now + Math.max(1, harness.pending.delay));
  assert.ok(ticks - ticksBeforeRecovery <= 4, 'recovery burst must stay within maxCatchUpTicks');
  scheduler.stop();
});

test('scheduler start is idempotent and stop cancels pending timers including from inside onTick', () => {
  const harness = createFakeTimerHarness(0);
  let ticks = 0;

  const scheduler = createTickScheduler({
    intervalMs: 50,
    now: harness.clock,
    setTimer: harness.setTimer,
    clearTimer: harness.clearTimer,
    onTick() {
      ticks++;
      if (ticks === 2) scheduler.stop();
    }
  });

  assert.equal(scheduler.running, false);
  scheduler.stop();
  scheduler.start();
  const firstId = harness.pending.id;
  scheduler.start();
  assert.equal(harness.pending.id, firstId, 'calling start twice must not register a duplicate timer');
  assert.equal(scheduler.running, true);

  harness.fireAt(50);
  assert.equal(ticks, 1);
  assert.ok(harness.pending, 'timer should stay scheduled while running');

  // Even with multiple ticks due, stopping inside onTick must halt immediately without rescheduling.
  harness.fireAt(200);
  assert.equal(ticks, 2);
  assert.equal(scheduler.running, false);
  assert.equal(harness.pending, null);

  // Stopping externally clears the active timer handle.
  scheduler.start();
  const restartedId = harness.pending.id;
  scheduler.stop();
  assert.equal(harness.pending, null);
  assert.ok(harness.cleared.includes(restartedId));
});

test('scheduler validates options', () => {
  assert.throws(() => createTickScheduler({ intervalMs: 0, onTick() {} }), RangeError);
  assert.throws(() => createTickScheduler({ intervalMs: -50, onTick() {} }), RangeError);
  assert.throws(() => createTickScheduler({ intervalMs: Number.NaN, onTick() {} }), RangeError);
  assert.throws(() => createTickScheduler({ intervalMs: 50, maxCatchUpTicks: 0, onTick() {} }), RangeError);
  assert.throws(() => createTickScheduler({ intervalMs: 50, maxCatchUpTicks: 1.5, onTick() {} }), RangeError);
  assert.throws(() => createTickScheduler({ intervalMs: 50, onTick: null }), TypeError);
});

test('real wall-clock scheduler maintains ~20 Hz average rate', async () => {
  const targetTicks = 25;
  let ticks = 0;
  const startedAt = performance.now();

  await new Promise((resolve) => {
    const scheduler = createTickScheduler({
      intervalMs: 1000 / TICK_RATE,
      onTick() {
        ticks++;
        if (ticks >= targetTicks) {
          scheduler.stop();
          resolve();
        }
      }
    });
    scheduler.start();
  });

  const elapsedMs = performance.now() - startedAt;
  const hz = (ticks * 1000) / elapsedMs;
  // Uncompensated setInterval drifts to ~16.1 Hz on Windows; drift correction stays near 20 Hz.
  assert.ok(hz >= 18.5 && hz <= 21.5, `expected ~20 Hz average rate, got ${hz.toFixed(2)} Hz over ${elapsedMs.toFixed(1)} ms`);
});

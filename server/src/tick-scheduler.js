export const DEFAULT_MAX_CATCH_UP_TICKS = 5;

// Drift-corrected monotonic tick scheduler (#265). Tracks the next scheduled tick
// timestamp against a monotonic clock so timer quantization or minor jitter does
// not accumulate drift, while capping catch-up ticks and discarding unrecoverable
// backlog to avoid a spiral of death after severe stalls or sustained overruns.
export function createTickScheduler({
  intervalMs,
  onTick,
  maxCatchUpTicks = DEFAULT_MAX_CATCH_UP_TICKS,
  now = () => performance.now(),
  setTimer = (fn, delay) => setTimeout(fn, delay),
  clearTimer = (id) => clearTimeout(id),
  scheduleImmediate = (fn) => setImmediate(fn),
  cancelImmediate = (id) => clearImmediate(id),
}) {
  if (!Number.isFinite(intervalMs) || intervalMs <= 0) {
    throw new RangeError('intervalMs must be a positive finite number');
  }
  if (!Number.isSafeInteger(maxCatchUpTicks) || maxCatchUpTicks < 1) {
    throw new RangeError('maxCatchUpTicks must be a positive integer');
  }
  if (typeof onTick !== 'function') {
    throw new TypeError('onTick must be a function');
  }

  let running = false;
  let generation = 0;
  let pendingHandle = null;
  let pendingCancel = null;
  let nextTickAt = 0;

  function clearPending() {
    if (pendingHandle === null) return;
    const handle = pendingHandle;
    const cancel = pendingCancel;
    pendingHandle = null;
    pendingCancel = null;
    cancel(handle);
  }

  function schedule(delayMs, gen) {
    if (!running || gen !== generation) return;
    if (delayMs <= 0) {
      // Yield to the event loop without paying an OS timer quantum (e.g. 15.625 ms on Windows).
      pendingCancel = cancelImmediate;
      pendingHandle = scheduleImmediate(() => step(gen));
    } else {
      pendingCancel = clearTimer;
      pendingHandle = setTimer(() => step(gen), delayMs);
    }
  }

  function step(gen) {
    if (!running || gen !== generation) return;
    pendingHandle = null;
    pendingCancel = null;

    const firedAt = now();
    let ran = 0;
    while (running && gen === generation && firedAt >= nextTickAt && ran < maxCatchUpTicks) {
      nextTickAt += intervalMs;
      ran++;
      onTick();
      if (!running || gen !== generation) return;
      if (now() - firedAt >= intervalMs) break;
    }
    if (!running || gen !== generation) return;

    const finishedAt = now();
    const maxLagMs = maxCatchUpTicks * intervalMs;
    if (ran > 0 && ((ran === maxCatchUpTicks && finishedAt >= nextTickAt) || finishedAt - nextTickAt >= maxLagMs)) {
      nextTickAt = finishedAt + intervalMs;
    }

    const delayMs = Math.max(0, Math.ceil(nextTickAt - finishedAt));
    schedule(delayMs, gen);
  }

  return {
    start() {
      if (running) return;
      running = true;
      const gen = ++generation;
      nextTickAt = now() + intervalMs;
      schedule(Math.ceil(intervalMs), gen);
    },
    stop() {
      running = false;
      clearPending();
    },
    get running() {
      return running;
    }
  };
}

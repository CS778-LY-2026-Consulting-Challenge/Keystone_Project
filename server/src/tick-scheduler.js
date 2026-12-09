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
  let timer = null;
  let nextTickAt = 0;

  function schedule(delayMs) {
    if (!running) return;
    timer = setTimer(step, delayMs);
  }

  function step() {
    timer = null;
    if (!running) return;

    const firedAt = now();
    let ran = 0;
    while (running && firedAt >= nextTickAt && ran < maxCatchUpTicks) {
      nextTickAt += intervalMs;
      ran++;
      onTick();
      if (running && now() - firedAt >= intervalMs) break;
    }
    if (!running) return;

    const finishedAt = now();
    const maxLagMs = maxCatchUpTicks * intervalMs;
    if (ran > 0 && ((ran === maxCatchUpTicks && finishedAt >= nextTickAt) || finishedAt - nextTickAt >= maxLagMs)) {
      nextTickAt = finishedAt + intervalMs;
    }

    const delayMs = Math.max(0, Math.ceil(nextTickAt - finishedAt));
    schedule(delayMs);
  }

  return {
    start() {
      if (running) return;
      running = true;
      nextTickAt = now() + intervalMs;
      schedule(Math.ceil(intervalMs));
    },
    stop() {
      running = false;
      if (timer !== null) {
        clearTimer(timer);
        timer = null;
      }
    },
    get running() {
      return running;
    }
  };
}

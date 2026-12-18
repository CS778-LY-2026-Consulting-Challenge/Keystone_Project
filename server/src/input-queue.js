// Per-connection input queue for free movement (#360, #361).
// Implements "Input timing" in shared/protocol-v0.md: inputs are scheduled on
// non-decreasing ticks in seq order, bounded to MAX_QUEUED_INPUTS entries.

export const MAX_QUEUED_INPUTS = 32;
export const MAX_TICK_LEAD = 10;

function mergeInto(folded, entry) {
  if (!folded) {
    return {
      move: entry.move,
      move2: entry.move2,
      placeBomb: entry.placeBomb,
      detonate: entry.detonate,
      throwBomb: entry.throwBomb,
      // Only present when Q was pressed (#430), so folded inputs from older clients look as before.
      ...(entry.skill && { skill: true }),
      lastSeq: entry.seq,
    };
  }
  folded.move = entry.move;
  folded.move2 = entry.move2;
  folded.placeBomb ||= entry.placeBomb;
  folded.detonate ||= entry.detonate;
  folded.throwBomb ||= entry.throwBomb;
  if (entry.skill) folded.skill = true;
  folded.lastSeq = entry.seq;
  return folded;
}

export class InputQueue {
  #entries = new Array(MAX_QUEUED_INPUTS);
  #head = 0;
  #count = 0;
  // Oldest inputs evicted on overflow wait here to be merged first at tick N.
  #carry = null;
  #carryTick = 0;

  get size() {
    return this.#count;
  }

  push(input, nextTick) {
    const targetTick = input.tick === undefined
      ? nextTick
      : Math.max(nextTick, Math.min(input.tick, nextTick + MAX_TICK_LEAD));

    if (this.#count === MAX_QUEUED_INPUTS) {
      const oldest = this.#entries[this.#head];
      this.#entries[this.#head] = undefined;
      this.#head = (this.#head + 1) % MAX_QUEUED_INPUTS;
      this.#count--;

      // Overflow folds the oldest queued input into what tick N will use.
      const dueTick = Math.min(oldest.tick, nextTick);
      this.#carryTick = this.#carry ? Math.min(this.#carryTick, dueTick) : dueTick;
      this.#carry = mergeInto(this.#carry, oldest);
    }

    if (this.#carry && this.#carryTick > targetTick) {
      this.#carryTick = targetTick;
    }

    // Pull forward queued entries after targetTick so ticks never decrease along the queue.
    for (let i = this.#count - 1; i >= 0; i--) {
      const slot = (this.#head + i) % MAX_QUEUED_INPUTS;
      const entry = this.#entries[slot];
      if (entry.tick <= targetTick) break;
      entry.tick = targetTick;
    }

    const tail = (this.#head + this.#count) % MAX_QUEUED_INPUTS;
    this.#entries[tail] = {
      tick: targetTick,
      seq: input.seq,
      move: input.move,
      move2: input.move2 ?? 'none',
      placeBomb: Boolean(input.placeBomb),
      detonate: Boolean(input.detonate),
      throwBomb: Boolean(input.throwBomb),
      ...(input.skill && { skill: true }),
    };
    this.#count++;
  }

  fold(tick) {
    let folded = null;

    if (this.#carry && this.#carryTick <= tick) {
      folded = this.#carry;
      this.#carry = null;
      this.#carryTick = 0;
    }

    while (this.#count > 0 && this.#entries[this.#head].tick <= tick) {
      const entry = this.#entries[this.#head];
      this.#entries[this.#head] = undefined;
      this.#head = (this.#head + 1) % MAX_QUEUED_INPUTS;
      this.#count--;
      folded = mergeInto(folded, entry);
    }

    return folded;
  }

  clear() {
    this.#entries.fill(undefined);
    this.#head = 0;
    this.#count = 0;
    this.#carry = null;
    this.#carryTick = 0;
  }
}

import test from 'node:test';
import assert from 'node:assert/strict';
import { InputQueue, MAX_QUEUED_INPUTS, MAX_TICK_LEAD } from '../src/input-queue.js';

const input = (seq, overrides = {}) => ({
  seq,
  move: 'none',
  placeBomb: false,
  ...overrides,
});

test('constants and empty queue behavior', () => {
  assert.equal(MAX_QUEUED_INPUTS, 32);
  assert.equal(MAX_TICK_LEAD, 10);

  const queue = new InputQueue();
  assert.equal(queue.size, 0);
  assert.equal(queue.fold(0), null);
  assert.equal(queue.fold(100), null);
});

test('unticked inputs take effect at nextTick and fold in seq order', () => {
  const queue = new InputQueue();
  queue.push(input(1, { move: 'right', move2: 'down', placeBomb: true }), 10);
  queue.push(input(2, { move: 'up', detonate: true }), 10); // missing move2 resets to 'none'
  queue.push(input(3, { move: 'left', move2: 'up', throwBomb: true }), 10);

  assert.equal(queue.size, 3);
  assert.equal(queue.fold(9), null);
  assert.deepEqual(queue.fold(10), {
    move: 'left',
    move2: 'up',
    placeBomb: true,
    detonate: true,
    throwBomb: true,
    lastSeq: 3,
  });
  assert.equal(queue.size, 0);
  assert.equal(queue.fold(10), null);
});

test('missing move2 counts as none and replaces an earlier move2 when folded', () => {
  const queue = new InputQueue();
  queue.push(input(1, { move: 'right', move2: 'down' }), 5);
  queue.push(input(2, { move: 'right' }), 5);

  assert.deepEqual(queue.fold(5), {
    move: 'right',
    move2: 'none',
    placeBomb: false,
    detonate: false,
    throwBomb: false,
    lastSeq: 2,
  });
});

test('protocol worked example: unticked stop pulls forward future input and leaves nothing for 110', () => {
  const queue = new InputQueue();
  queue.push(input(10, { tick: 110, move: 'right', placeBomb: false }), 101);
  queue.push(input(11, { move: 'none', placeBomb: false }), 101);

  assert.equal(queue.size, 2);
  assert.deepEqual(queue.fold(101), {
    move: 'none',
    move2: 'none',
    placeBomb: false,
    detonate: false,
    throwBomb: false,
    lastSeq: 11,
  });
  assert.equal(queue.size, 0);
  assert.equal(queue.fold(110), null);
});

test('target tick clamps both past ticks to N and far-future ticks to N + 10', () => {
  const queue = new InputQueue();

  // Past ticks (including 0) clamp up to N = 101.
  queue.push(input(1, { tick: 0, move: 'up' }), 101);
  queue.push(input(2, { tick: 100, move: 'down' }), 101);
  // Boundary N + 10 = 111 is allowed; N + 11 and huge values clamp down to 111.
  queue.push(input(3, { tick: 111, move: 'left', placeBomb: true }), 101);
  queue.push(input(4, { tick: 112, move: 'right' }), 101);
  queue.push(input(5, { tick: Number.MAX_SAFE_INTEGER, move: 'up', detonate: true }), 101);

  assert.equal(queue.fold(100), null);
  assert.deepEqual(queue.fold(101), {
    move: 'down',
    move2: 'none',
    placeBomb: false,
    detonate: false,
    throwBomb: false,
    lastSeq: 2,
  });

  for (let t = 102; t <= 110; t++) {
    assert.equal(queue.fold(t), null, `nothing due at tick ${t}`);
  }

  assert.deepEqual(queue.fold(111), {
    move: 'up',
    move2: 'none',
    placeBomb: true,
    detonate: true,
    throwBomb: false,
    lastSeq: 5,
  });
  assert.equal(queue.size, 0);
});

test('tick 0 is honored when nextTick is 0', () => {
  const queue = new InputQueue();
  queue.push(input(1, { tick: 0, move: 'right' }), 0);

  assert.deepEqual(queue.fold(0), {
    move: 'right',
    move2: 'none',
    placeBomb: false,
    detonate: false,
    throwBomb: false,
    lastSeq: 1,
  });
});

test('pull-forward preserves bomb, detonate and throw presses and keeps earlier ticks intact', () => {
  const queue = new InputQueue();
  queue.push(input(1, { tick: 102, move: 'up' }), 101);
  queue.push(input(2, { tick: 106, move: 'right', placeBomb: true }), 101);
  queue.push(input(3, { tick: 108, move: 'down', move2: 'right', detonate: true }), 101);
  queue.push(input(4, { tick: 110, move: 'left', throwBomb: true }), 101);
  // Pull seq 2, 3, 4 forward to tick 104 without disturbing seq 1 at tick 102.
  queue.push(input(5, { tick: 104, move: 'none' }), 101);

  assert.equal(queue.fold(101), null);
  assert.deepEqual(queue.fold(102), {
    move: 'up',
    move2: 'none',
    placeBomb: false,
    detonate: false,
    throwBomb: false,
    lastSeq: 1,
  });
  assert.equal(queue.fold(103), null);
  assert.deepEqual(queue.fold(104), {
    move: 'none',
    move2: 'none',
    placeBomb: true,
    detonate: true,
    throwBomb: true,
    lastSeq: 5,
  });
  for (let t = 105; t <= 111; t++) {
    assert.equal(queue.fold(t), null);
  }
});

test('overflow at 32 folds the oldest queued input into tick N immediately', () => {
  const queue = new InputQueue();
  for (let seq = 1; seq <= MAX_QUEUED_INPUTS; seq++) {
    queue.push(input(seq, {
      tick: 110,
      move: seq === 1 ? 'up' : 'right',
      move2: seq === 1 ? 'left' : 'none',
      placeBomb: seq === 1,
    }), 101);
  }
  assert.equal(queue.size, 32);
  assert.equal(queue.fold(101), null);

  // 33rd input evicts seq 1 into tick 101's carry before adding seq 33.
  queue.push(input(33, { tick: 110, move: 'down', detonate: true }), 101);
  assert.equal(queue.size, 32);

  assert.deepEqual(queue.fold(101), {
    move: 'up',
    move2: 'left',
    placeBomb: true,
    detonate: false,
    throwBomb: false,
    lastSeq: 1,
  });
  assert.equal(queue.size, 32);
  assert.equal(queue.fold(109), null);

  assert.deepEqual(queue.fold(110), {
    move: 'down',
    move2: 'none',
    placeBomb: false,
    detonate: true,
    throwBomb: false,
    lastSeq: 33,
  });
  assert.equal(queue.size, 0);
});

test('overflow carry merges ahead of queued inputs also due at tick N', () => {
  const queue = new InputQueue();
  queue.push(input(1, { tick: 101, move: 'up', placeBomb: true }), 101);
  queue.push(input(2, { tick: 101, move: 'down', move2: 'right', detonate: true }), 101);
  for (let seq = 3; seq <= MAX_QUEUED_INPUTS; seq++) {
    queue.push(input(seq, { tick: 105, move: 'left' }), 101);
  }
  // 33rd input evicts seq 1 into carry for tick 101; seq 2 remains at front of queue for tick 101.
  queue.push(input(33, { tick: 105, move: 'right', throwBomb: true }), 101);
  assert.equal(queue.size, 32);

  assert.deepEqual(queue.fold(101), {
    move: 'down',
    move2: 'right',
    placeBomb: true,
    detonate: true,
    throwBomb: false,
    lastSeq: 2,
  });
  assert.equal(queue.size, 31);

  assert.deepEqual(queue.fold(105), {
    move: 'right',
    move2: 'none',
    placeBomb: false,
    detonate: false,
    throwBomb: true,
    lastSeq: 33,
  });
  assert.equal(queue.size, 0);
});

test('repeated overflow stays bounded at 32 and preserves seq order and bomb flags', () => {
  const queue = new InputQueue();
  for (let seq = 1; seq <= 100; seq++) {
    queue.push(input(seq, {
      tick: 110,
      move: seq === 68 ? 'left' : 'right',
      move2: seq === 68 ? 'up' : 'none',
      placeBomb: seq === 1,
      detonate: seq === 40,
      throwBomb: seq === 95,
    }), 101);
    assert.ok(queue.size <= MAX_QUEUED_INPUTS);
  }
  assert.equal(queue.size, 32);

  // seq 1..68 were evicted into tick 101's carry; seq 69..100 remain queued for tick 110.
  assert.deepEqual(queue.fold(101), {
    move: 'left',
    move2: 'up',
    placeBomb: true,
    detonate: true,
    throwBomb: false,
    lastSeq: 68,
  });
  assert.equal(queue.fold(109), null);
  assert.deepEqual(queue.fold(110), {
    move: 'right',
    move2: 'none',
    placeBomb: false,
    detonate: false,
    throwBomb: true,
    lastSeq: 100,
  });
  assert.equal(queue.size, 0);
});

test('overflow combined with unticked pull-forward folds all 33 inputs in seq order at N', () => {
  const queue = new InputQueue();
  for (let seq = 1; seq <= MAX_QUEUED_INPUTS; seq++) {
    queue.push(input(seq, { tick: 110, move: 'right', placeBomb: seq === 1, detonate: seq === 17 }), 101);
  }
  // 33rd input has no tick: evicts seq 1 to tick 101 carry, pulls seq 2..32 to 101, appends seq 33 at 101.
  queue.push(input(33, { move: 'none', throwBomb: true }), 101);
  assert.equal(queue.size, 32);

  assert.deepEqual(queue.fold(101), {
    move: 'none',
    move2: 'none',
    placeBomb: true,
    detonate: true,
    throwBomb: true,
    lastSeq: 33,
  });
  assert.equal(queue.size, 0);
  assert.equal(queue.fold(110), null);
});

test('overflow with earlier future target tick folds oldest at N and pulls remaining to target tick', () => {
  const queue = new InputQueue();
  for (let seq = 1; seq <= MAX_QUEUED_INPUTS; seq++) {
    queue.push(input(seq, { tick: 108, move: seq === 1 ? 'up' : 'right', placeBomb: seq === 2 }), 101);
  }
  queue.push(input(33, { tick: 103, move: 'left' }), 101);
  assert.equal(queue.size, 32);

  assert.deepEqual(queue.fold(101), {
    move: 'up',
    move2: 'none',
    placeBomb: false,
    detonate: false,
    throwBomb: false,
    lastSeq: 1,
  });
  assert.equal(queue.fold(102), null);
  assert.deepEqual(queue.fold(103), {
    move: 'left',
    move2: 'none',
    placeBomb: true,
    detonate: false,
    throwBomb: false,
    lastSeq: 33,
  });
  assert.equal(queue.size, 0);
  assert.equal(queue.fold(108), null);
});

test('ackSeq never goes backwards across ring-buffer wraparound, pull-forwards and overflows', () => {
  const queue = new InputQueue();
  const dirs = ['none', 'up', 'down', 'left', 'right'];
  let seq = 0;
  let lastAckSeq = 0;
  let pushedBombs = 0;
  let foldedBombs = 0;

  // Deterministic LCG to exercise wraparound, bursts, pull-forwards, clamping and overflow.
  let seed = 0x5eed1234;
  const nextRand = () => {
    seed = (Math.imul(seed, 1664525) + 1013904223) >>> 0;
    return seed;
  };

  for (let tick = 1; tick <= 60; tick++) {
    const burst = nextRand() % 45; // exceeds MAX_QUEUED_INPUTS regularly
    for (let i = 0; i < burst; i++) {
      seq++;
      const kind = nextRand() % 5;
      const tickField = kind === 0 ? undefined
        : kind === 1 ? Math.max(0, tick - 3)
        : kind === 2 ? tick + (nextRand() % 11)
        : kind === 3 ? tick + 25
        : tick;
      const placeBomb = (nextRand() % 37) === 0;
      if (placeBomb) pushedBombs++;
      queue.push({
        seq,
        move: dirs[nextRand() % dirs.length],
        move2: (nextRand() % 3) === 0 ? undefined : dirs[nextRand() % dirs.length],
        placeBomb,
        detonate: (nextRand() % 53) === 0,
        throwBomb: (nextRand() % 61) === 0,
        ...(tickField !== undefined && { tick: tickField }),
      }, tick);
      assert.ok(queue.size <= MAX_QUEUED_INPUTS);
    }

    const folded = queue.fold(tick);
    if (folded) {
      assert.ok(folded.lastSeq > lastAckSeq, `ackSeq must advance: ${folded.lastSeq} > ${lastAckSeq}`);
      lastAckSeq = folded.lastSeq;
      if (folded.placeBomb) foldedBombs++;
    }
  }

  // Drain remaining future ticks.
  for (let tick = 61; tick <= 75; tick++) {
    const folded = queue.fold(tick);
    if (folded) {
      assert.ok(folded.lastSeq > lastAckSeq);
      lastAckSeq = folded.lastSeq;
      if (folded.placeBomb) foldedBombs++;
    }
  }

  assert.equal(lastAckSeq, seq);
  assert.equal(queue.size, 0);
  if (pushedBombs > 0) assert.ok(foldedBombs > 0);
});

test('clear discards both queued entries and overflow carry', () => {
  const queue = new InputQueue();
  for (let seq = 1; seq <= 35; seq++) {
    queue.push(input(seq, { tick: 110, move: 'right', placeBomb: true }), 101);
  }
  assert.equal(queue.size, 32);

  queue.clear();
  assert.equal(queue.size, 0);
  assert.equal(queue.fold(101), null);
  assert.equal(queue.fold(110), null);
  assert.equal(queue.fold(Infinity), null);

  // Queue remains reusable after clear.
  queue.push(input(1, { tick: 5, move: 'up' }), 5);
  assert.equal(queue.size, 1);
  assert.deepEqual(queue.fold(5), {
    move: 'up',
    move2: 'none',
    placeBomb: false,
    detonate: false,
    throwBomb: false,
    lastSeq: 1,
  });
});

test('fold result has exact fields and is isolated from caller mutations', () => {
  const queue = new InputQueue();
  const raw = input(1, { tick: 10, move: 'right', move2: 'up', placeBomb: true });
  queue.push(raw, 10);
  raw.move = 'left';
  raw.placeBomb = false;

  const folded = queue.fold(10);
  assert.deepEqual(Object.keys(folded).sort(), ['detonate', 'lastSeq', 'move', 'move2', 'placeBomb', 'throwBomb']);
  assert.equal(folded.move, 'right');
  assert.equal(folded.placeBomb, true);
});

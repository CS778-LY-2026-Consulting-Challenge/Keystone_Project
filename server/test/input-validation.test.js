import test from 'node:test';
import assert from 'node:assert/strict';
import { decode } from '../src/protocol.js';

const encode = (obj) => JSON.stringify(obj);
const baseInput = (overrides = {}) => ({
  v: 0,
  type: 'input',
  seq: 1,
  move: 'right',
  placeBomb: false,
  ...overrides,
});

const assertInvalid = (payload, label) => {
  const result = decode(typeof payload === 'string' ? payload : encode(payload));
  assert.deepEqual(result, { error: { code: 'INVALID_MESSAGE', fatal: false } }, label);
};

test('legacy input messages without tick or move2 keep working unchanged', () => {
  const msg = baseInput();
  const result = decode(encode(msg));
  assert.deepEqual(result, { message: msg });
  assert.equal('tick' in result.message, false);
  assert.equal('move2' in result.message, false);

  const withActions = baseInput({ detonate: true, throwBomb: false });
  assert.deepEqual(decode(encode(withActions)), { message: withActions });
});

test('accepts valid optional tick values on input', () => {
  for (const tick of [0, 1, 101, Number.MAX_SAFE_INTEGER]) {
    const msg = baseInput({ tick });
    assert.deepEqual(decode(encode(msg)), { message: msg }, `tick=${tick}`);
  }
});

test('rejects invalid tick values with non-fatal INVALID_MESSAGE', () => {
  for (const [label, payload] of [
    ['negative -1', baseInput({ tick: -1 })],
    ['negative -100', baseInput({ tick: -100 })],
    ['float 1.5', baseInput({ tick: 1.5 })],
    ['float 0.1', baseInput({ tick: 0.1 })],
    ['unsafe integer', `{"v":0,"type":"input","seq":1,"move":"right","placeBomb":false,"tick":9007199254740992}`],
    ['huge number', `{"v":0,"type":"input","seq":1,"move":"right","placeBomb":false,"tick":1e20}`],
    ['null', baseInput({ tick: null })],
    ['numeric string', baseInput({ tick: '10' })],
    ['empty string', baseInput({ tick: '' })],
    ['boolean true', baseInput({ tick: true })],
    ['boolean false', baseInput({ tick: false })],
    ['object', baseInput({ tick: {} })],
    ['array', baseInput({ tick: [10] })],
  ]) {
    assertInvalid(payload, `tick ${label}`);
  }
});

test('accepts all five cardinal/none directions for optional move2', () => {
  for (const move2 of ['none', 'up', 'down', 'left', 'right']) {
    const msg = baseInput({ move2 });
    assert.deepEqual(decode(encode(msg)), { message: msg }, `move2=${move2}`);
  }
});

test('rejects invalid move2 values with non-fatal INVALID_MESSAGE', () => {
  for (const [label, move2] of [
    ['empty string', ''],
    ['unknown direction', 'north'],
    ['uppercase', 'UP'],
    ['diagonal', 'up-right'],
    ['prototype toString', 'toString'],
    ['prototype constructor', 'constructor'],
    ['prototype valueOf', 'valueOf'],
    ['__proto__', '__proto__'],
    ['null', null],
    ['number', 0],
    ['boolean true', true],
    ['boolean false', false],
    ['object', {}],
    ['array', ['up']],
  ]) {
    assertInvalid(baseInput({ move2 }), `move2 ${label}`);
  }
});

test('accepts full free-movement input combining tick, move2 and action flags', () => {
  const msg = baseInput({
    seq: 42,
    move: 'right',
    move2: 'down',
    placeBomb: true,
    detonate: false,
    throwBomb: true,
    tick: 105,
  });
  assert.deepEqual(decode(encode(msg)), { message: msg });
});

test('other input validation errors still fail when tick and move2 are valid', () => {
  assertInvalid(baseInput({ seq: 0, tick: 10, move2: 'up' }), 'seq 0');
  assertInvalid(baseInput({ move: 'diagonal', tick: 10, move2: 'up' }), 'bad move');
  assertInvalid(baseInput({ placeBomb: 'yes', tick: 10, move2: 'up' }), 'bad placeBomb');
  assertInvalid(baseInput({ detonate: 1, tick: 10, move2: 'up' }), 'bad detonate');
  assertInvalid(baseInput({ throwBomb: null, tick: 10, move2: 'up' }), 'bad throwBomb');
});

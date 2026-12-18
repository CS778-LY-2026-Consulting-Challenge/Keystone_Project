import { CHARACTERS } from './roster.js';

const positive = (n) => Number.isSafeInteger(n) && n > 0;
export const MATCH_LEFT_CLOSE_CODE = 4001;
export const OVERLOADED_CLOSE_CODE = 4002;
export const directions = { up: [0, -1], down: [0, 1], left: [-1, 0], right: [1, 0], none: [0, 0] };

// Return normalized input or a protocol error; never coerce JSON field types.
export function decode(data, binary = false) {
  let message;
  try { message = binary ? null : JSON.parse(data.toString()); } catch { /* invalid JSON */ }
  const fail = (code = 'INVALID_MESSAGE', fatal = false) => ({ error: { code, fatal,
    ...(['create_room', 'join_room', 'join_playtest', 'find_match', 'play_again'].includes(message?.type) && positive(message?.requestId)
      ? { requestId: message.requestId } : {}) } });
  if (!message || typeof message !== 'object' || Array.isArray(message)) return fail();
  if (!Number.isSafeInteger(message.v) || message.v < 0) return fail();
  // Correlating a recognized request does not change version-error precedence.
  if (message.v !== 0) return fail('UNSUPPORTED_VERSION', true);
  const { type } = message;
  if (type === 'sample_ping' || type === 'client_sample') {
    if (typeof message.matchId !== 'string' || message.matchId.length !== 36) return fail();
    if (type === 'sample_ping') return positive(message.sentMs) ? { message } : fail();
    if (message.sentMs !== undefined && !positive(message.sentMs)) return fail();
    const { pingMs, fps, browser, width, height, dpr, canvasWidth, canvasHeight } = message;
    for (const key of ['minFps', 'lowFpsMs', 'maxSnapshotGapMs', 'maxSocketGapMs', 'skippedTicks', 'snapshots',
      'maxFrameMs', 'maxSnapshotsPerFrame']) {
      const value = message[key];
      if (value !== undefined && (!Number.isSafeInteger(value) || value < 0 || value > (key === 'minFps' ? 1000 : 60000))) return fail();
    }
    if (dpr !== undefined && (!Number.isFinite(dpr) || dpr < 0.25 || dpr > 16)) return fail();
    if (![canvasWidth, canvasHeight].every(n => n === undefined || (positive(n) && n <= 32768))) return fail();
    if (![pingMs, fps].every(n => Number.isSafeInteger(n) && n >= 0) || pingMs > 60000 || fps > 1000 ||
        ![width, height].every(n => positive(n) && n <= 32768) ||
        !['chrome', 'edge', 'firefox', 'safari', 'opera', 'other', 'native'].includes(browser)) return fail();
    return { message };
  }
  if (type === 'input') {
    if (!positive(message.seq) || typeof message.move !== 'string' ||
        !Object.hasOwn(directions, message.move) || typeof message.placeBomb !== 'boolean' ||
        (message.detonate !== undefined && typeof message.detonate !== 'boolean') ||
        (message.throwBomb !== undefined && typeof message.throwBomb !== 'boolean') ||
        (message.skill !== undefined && typeof message.skill !== 'boolean') ||
        (message.tick !== undefined && (!Number.isSafeInteger(message.tick) || message.tick < 0)) ||
        (message.move2 !== undefined && (typeof message.move2 !== 'string' || !Object.hasOwn(directions, message.move2)))) {
      return fail();
    }
    return { message };
  }
  if (type === 'start_match' || type === 'cancel_matchmaking') return { message };
  if (type === 'play_again') return positive(message.requestId) ? { message } : fail();
  if (type === 'knockout_choice') {
    if (!['ghost', 'spectate'].includes(message.choice)) return fail();
    if (message.targetPlayerId !== undefined && (message.choice !== 'ghost' || !positive(message.targetPlayerId))) return fail();
    return { message };
  }
  if (type === 'spectate_target') return positive(message.targetPlayerId) ? { message } : fail();
  if (type === 'snapshot_ack' || type === 'snapshot_sync') {
    const minimum = type === 'snapshot_ack' ? 0 : -1;
    return Number.isSafeInteger(message.tick) && message.tick >= minimum ? { message } : fail();
  }
  if (type === 'resume_match') {
    return typeof message.token === 'string' && /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/.test(message.token)
      ? { message } : fail();
  }
  if (type === 'client_ready') return typeof message.ready === 'boolean' ? { message } : fail();
  if (type === 'switch_squad') return positive(message.squadId) ? { message } : fail();
  if (!['create_room', 'join_room', 'join_playtest', 'find_match'].includes(type) || !positive(message.requestId) ||
      typeof message.displayName !== 'string' || (message.character !== undefined && typeof message.character !== 'string') ||
      (type === 'join_room' && typeof message.inviteCode !== 'string') ||
      ((type === 'join_room' || type === 'join_playtest') && message.squadId !== undefined && !positive(message.squadId))) return fail();
  const displayName = message.displayName.trim();
  if (!displayName || Array.from(displayName).length > 24 || /[\u0000-\u001f\u007f-\u009f]/u.test(displayName)) return fail('INVALID_NAME');
  const normalized = { ...message, displayName };
  // A name this server has no sheet for, for example from a newer client, means a random character (#236).
  if (normalized.character !== undefined && !CHARACTERS.includes(normalized.character)) delete normalized.character;
  if (type === 'join_room') {
    normalized.inviteCode = message.inviteCode.trim().replace(/[a-z]/g, (c) => c.toUpperCase());
    if (!/^[A-Z0-9]{6}$/.test(normalized.inviteCode)) return fail('ROOM_NOT_FOUND');
  }
  return { message: normalized };
}

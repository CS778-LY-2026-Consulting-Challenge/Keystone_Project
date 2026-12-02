const positive = (n) => Number.isSafeInteger(n) && n > 0;
export const directions = { up: [0, -1], down: [0, 1], left: [-1, 0], right: [1, 0], none: [0, 0] };

// Return normalized input or a protocol error; never coerce JSON field types.
export function decode(data, binary = false) {
  let message;
  try { message = binary ? null : JSON.parse(data.toString()); } catch { /* invalid JSON */ }
  const fail = (code = 'INVALID_MESSAGE', fatal = false) => ({ error: { code, fatal,
    ...(['create_room', 'join_room'].includes(message?.type) && positive(message?.requestId)
      ? { requestId: message.requestId } : {}) } });
  if (!message || typeof message !== 'object' || Array.isArray(message)) return fail();
  if (!Number.isSafeInteger(message.v) || message.v < 0) return fail();
  // Correlating a recognized request does not change version-error precedence.
  if (message.v !== 0) return fail('UNSUPPORTED_VERSION', true);
  const { type } = message;
  if (type === 'input') {
    if (!positive(message.seq) || typeof message.move !== 'string' ||
        !Object.hasOwn(directions, message.move) || typeof message.placeBomb !== 'boolean') return fail();
    return { message };
  }
  if (type === 'start_match') return { message };
  if (type === 'client_ready') return typeof message.ready === 'boolean' ? { message } : fail();
  if (!['create_room', 'join_room'].includes(type) || !positive(message.requestId) ||
      typeof message.displayName !== 'string' || (type === 'join_room' && typeof message.inviteCode !== 'string')) return fail();
  const displayName = message.displayName.trim();
  if (!displayName || Array.from(displayName).length > 24 || /[\u0000-\u001f\u007f-\u009f]/u.test(displayName)) return fail('INVALID_NAME');
  const normalized = { ...message, displayName };
  if (type === 'join_room') {
    normalized.inviteCode = message.inviteCode.trim().replace(/[a-z]/g, (c) => c.toUpperCase());
    if (!/^[A-Z0-9]{6}$/.test(normalized.inviteCode)) return fail('ROOM_NOT_FOUND');
  }
  return { message: normalized };
}

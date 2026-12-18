import { randomInt } from 'node:crypto';
import characterNames from './characters.json' with { type: 'json' };

const firstNames = ['Ari', 'Alex', 'Charlie', 'Eden', 'Hana', 'Jamie', 'Jules', 'Kai',
  'Leo', 'Mika', 'Morgan', 'Noor', 'Riley', 'Sam', 'Taylor', 'Tui'];
const lastNames = ['Chen', 'Diaz', 'Kaur', 'Kim', 'Lee', 'Li', 'Martin', 'Ngata',
  'Patel', 'Reed', 'Singh', 'Tan'];
const nicknames = ['Bluebell', 'Cedar', 'Cloud Nine', 'Copper', 'fern', 'Firefly', 'hazel', 'Juniper',
  'kiwibird', 'Lemon Drop', 'Little Owl', 'Mango', 'mochi', 'Paper Kite', 'Peaches', 'Pip', 'ruru', 'Skyline'];
const lastInitials = [...new Set(lastNames.map(last => last[0]))];
const names = [...firstNames, ...nicknames, ...firstNames.flatMap(first => [
  ...lastNames.map(last => `${first} ${last}`),
  ...lastInitials.map(initial => `${first} ${initial}.`),
  ...lastNames.map(last => `${first}${last}`),
])];

// Player characters (#236): the five classes with a skill first (#378, docs/design/five-classes.md), then the others.
// client/tools/sprites/make_sprites.gd writes characters.json along with the sprites, and the client draws each
// name from client/assets/player/characters/<name>.png. A client that doesn't know a name keeps its old sprites.
export const CHARACTERS = Object.freeze(characterNames);
export const MAX_DISPLAY_NAME_LENGTH = 24;

// Ensures a player's displayName is unique within a room (case-insensitively) while staying within
// the 24 Unicode code point limit: "Alice" -> "Alice (2)", "Alice (3)", ...
export function uniqueDisplayName(desired, existingNames) {
  const used = new Set(Array.from(existingNames, name => name.toLowerCase()));
  if (!used.has(desired.toLowerCase())) return desired;
  const basePoints = Array.from(desired);
  for (let n = 2; ; n++) {
    const suffix = ` (${n})`;
    const maxBase = MAX_DISPLAY_NAME_LENGTH - suffix.length;
    const prefix = basePoints.slice(0, maxBase).join('').trimEnd();
    const candidate = `${prefix}${suffix}`;
    if (!used.has(candidate.toLowerCase())) return candidate;
  }
}

export function randomCharacter() {
  return CHARACTERS[randomInt(CHARACTERS.length)];
}

export function unusedId(ids) {
  let id;
  do {
    id = randomInt(1, 2 ** 48);
  } while (ids.has(id));
  ids.add(id);
  return id;
}

export function shuffle(items) {
  for (let i = items.length - 1; i > 0; i--) {
    const j = randomInt(i + 1);
    [items[i], items[j]] = [items[j], items[i]];
  }
  return items;
}

export function fillBots(humans, playerIds, maxSeats, squadSize, maxBots = maxSeats - humans.length) {
  const limit = Math.max(0, Math.min(maxBots, maxSeats - humans.length));
  if (limit === 0) return [];
  const usedNames = new Set(humans.map(player => player.displayName.toLowerCase()));
  const botNames = shuffle(names.filter(name => !usedNames.has(name.toLowerCase())));
  const squadSizes = new Map();
  for (const { squadId } of humans) squadSizes.set(squadId, (squadSizes.get(squadId) ?? 0) + 1);
  const squadIds = new Set(squadSizes.keys());
  const bots = [];
  const addBot = squadId => bots.push({ playerId: unusedId(playerIds), squadId, displayName: botNames.pop() });
  // Complete every human squad first, then add whole bot squads until the match is full or maxBots is reached.
  for (const [squadId, size] of squadSizes) {
    for (let seat = size; seat < squadSize && bots.length < limit; seat++) addBot(squadId);
  }
  while (bots.length < limit) {
    const squadId = unusedId(squadIds);
    for (let seat = 0; seat < squadSize && bots.length < limit; seat++) addBot(squadId);
  }
  return bots;
}

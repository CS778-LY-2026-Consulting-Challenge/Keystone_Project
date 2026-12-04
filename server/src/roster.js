import { randomInt } from 'node:crypto';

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

export function fillBots(humans, playerIds, maxSeats, squadSize) {
  const usedNames = new Set(humans.map(player => player.displayName.toLowerCase()));
  const botNames = shuffle(names.filter(name => !usedNames.has(name.toLowerCase())));
  let squadId = humans[0].squadId;
  const squadIds = new Set([squadId]);
  const bots = [];
  for (let seat = humans.length; seat < maxSeats; seat++) {
    if (seat % squadSize === 0) squadId = unusedId(squadIds);
    bots.push({ playerId: unusedId(playerIds), squadId, displayName: botNames.pop() });
  }
  return bots;
}

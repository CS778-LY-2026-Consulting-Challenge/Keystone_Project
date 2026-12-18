import { readFileSync } from 'node:fs';
import { withZones } from './zones.js';
import { MAP } from './game.js';

// Special ground in map.terrain, one character per tile. '.' is plain floor.
export const TERRAIN = Object.freeze({ i: 'ice', m: 'mud', q: 'quicksand', v: 'vent', g: 'cover', h: 'healing' });

// Each file has one row per line. client/tools/sprites/make_island.gd writes them: do not edit them by hand.
function readRows(file) {
  return readFileSync(new URL(`./maps/${file}`, import.meta.url), 'utf8').trim().split(/\r?\n/);
}

function loadMap(name) {
  const rows = readRows(`${name}.txt`);
  return withZones({ name, width: rows[0].length, height: rows.length, tiles: rows.join(''),
    terrain: readRows(`${name}_terrain.txt`).join('') });
}

// To add a map, add it here. MAP_NAME picks the one the server plays (see index.js).
export const MAPS = Object.freeze({ arena: MAP, island: loadMap('island') });

export function getMap(name) {
  if (!Object.hasOwn(MAPS, name)) throw new Error(`Invalid MAP_NAME: choose ${Object.keys(MAPS).join(' or ')}`);
  return MAPS[name];
}

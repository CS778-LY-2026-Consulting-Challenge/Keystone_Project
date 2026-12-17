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
  let tiles = rows.join('');
  if (name === 'island') {
    const grid = rows.map(row => [...row]);
    const { origin: [ox, oy], wallGroups } = JSON.parse(
      readFileSync(new URL('./maps/island_final_layout.json', import.meta.url), 'utf8')
    );
    for (let y = 0; y < 16; y++) {
      for (let x = 0; x < 16; x++) {
        if (Math.abs(x - 7.5) + Math.abs(y - 7.5) <= 10) grid[oy + y][ox + x] = '.';
      }
    }
    for (const [x, y] of wallGroups.flat()) grid[oy + y][ox + x] = '#';
    for (const i of [4249, 4957, 5750, 5042]) grid[Math.floor(i / 100)][i % 100] = '+';
    const { pillars, cleared, crates = [] } = JSON.parse(
      readFileSync(new URL('./maps/island_lanes.json', import.meta.url), 'utf8')
    );
    for (const i of pillars) grid[Math.floor(i / 100)][i % 100] = '#';
    for (const i of cleared) grid[Math.floor(i / 100)][i % 100] = '.';
    for (const i of crates) grid[Math.floor(i / 100)][i % 100] = '+';
    tiles = grid.flat().join('');
  }
  return withZones({ name, width: rows[0].length, height: rows.length, tiles,
    terrain: readRows(`${name}_terrain.txt`).join('') });
}

// To add a map, add it here. MAP_NAME picks the one the server plays (see index.js).
export const MAPS = Object.freeze({ arena: MAP, island: loadMap('island') });

export function getMap(name) {
  if (!Object.hasOwn(MAPS, name)) throw new Error(`Invalid MAP_NAME: choose ${Object.keys(MAPS).join(' or ')}`);
  return MAPS[name];
}

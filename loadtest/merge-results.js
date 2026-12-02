#!/usr/bin/env node
// Combines the result files that fake-players.js --out wrote on several computers (#124)
// into one table per step. Percentiles are recomputed from every computer's samples.
//
// Usage: node loadtest/merge-results.js a.json b.json c.json [--csv]

import { readFileSync } from 'node:fs';
import { parseArgs } from 'node:util';

const { values: opts, positionals: files } = parseArgs({ allowPositionals: true,
  options: { csv: { type: 'boolean', default: false }, help: { type: 'boolean', short: 'h', default: false } } });
if (opts.help || files.length === 0) {
  console.log('node loadtest/merge-results.js FILE... [--csv]');
  process.exit(files.length === 0 && !opts.help ? 2 : 0);
}

const runs = files.map((file) => ({ file, ...JSON.parse(readFileSync(file, 'utf8')) }));
for (const run of runs) {
  if (run.version !== 1) { console.error(`${run.file}: unknown result version ${run.version}`); process.exit(2); }
}
const steps = runs[0].steps.join(',');
const mismatch = runs.find((run) => run.steps.join(',') !== steps);
if (mismatch) { console.error(`${mismatch.file} used steps ${mismatch.steps.join(',')}, not ${steps}`); process.exit(2); }
const machines = runs.map((run) => run.machine);
if (new Set(machines).size !== machines.length) console.warn(`Warning: the same --machine appears twice (${machines.join(', ')}).`);
const expected = Number(runs[0].machine.split('/')[1]);
if (runs.length !== expected) console.warn(`Warning: ${runs.length} files, but the runs were split across ${expected} computers.`);

const percentile = (sorted, p) => sorted.length ? sorted[Math.min(sorted.length - 1, Math.floor(sorted.length * p))] : null;
const round = (n) => Number.isFinite(n) ? Math.round(n * 10) / 10 : null;

const rows = runs[0].steps.map((target, i) => {
  const parts = runs.map((run) => run.stepResults[i]).filter(Boolean);
  const sum = (key) => parts.reduce((n, part) => n + part[key], 0);
  const acks = parts.flatMap((part) => part.ackSamples).sort((a, b) => a - b);
  const playing = sum('playing');
  const mins = parts.filter((part) => part.playing && part.snapshotsPerSecond.min !== null).map((part) => part.snapshotsPerSecond.min);
  const weighted = parts.reduce((n, part) => n + (part.snapshotsPerSecond.avg ?? 0) * part.playing, 0);
  return {
    step: i + 1, target, computers: parts.length, players: sum('players'), playing, failed: sum('failed'),
    setupSecondsMax: round(Math.max(...parts.map((part) => part.setupSeconds ?? 0))),
    snapshotsMin: round(mins.length ? Math.min(...mins) : NaN), snapshotsAvg: round(playing ? weighted / playing : NaN),
    inputs: sum('inputs'), bombs: sum('bombs'), acks: acks.length,
    ackP50: percentile(acks, 0.5), ackP95: percentile(acks, 0.95), ackP99: percentile(acks, 0.99), ackMax: acks.at(-1) ?? null
  };
});

const columns = ['step', 'target', 'computers', 'players', 'playing', 'failed', 'setupSecondsMax', 'snapshotsMin',
  'snapshotsAvg', 'inputs', 'bombs', 'acks', 'ackP50', 'ackP95', 'ackP99', 'ackMax'];
if (opts.csv) {
  console.log(columns.join(','));
  for (const row of rows) console.log(columns.map((c) => row[c] ?? '').join(','));
} else {
  console.log(`${runs.length} result files, url ${[...new Set(runs.map((run) => run.url))].join(', ')}`);
  console.table(rows.map((row) => Object.fromEntries(columns.map((c) => [c, row[c] ?? '-']))));
  for (const run of runs) {
    for (const [name, errors] of Object.entries(run.errors ?? {})) console.log(`  ${run.machine} ${name}: ${errors.join(', ')}`);
  }
}

#!/usr/bin/env node
// Combines the result files that fake-players.js --out wrote on several computers (#124)
// into one table per step. Percentiles are recomputed from every computer's samples.
// A step that is not complete on every computer gets the status "incomplete" and exit code 1.
// Files that are not from the same run are refused with exit code 2.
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
const refuse = (message) => { console.error(message); process.exit(2); };
for (const run of runs) {
  if (run.version !== 2) refuse(`${run.file}: unknown result version ${run.version}`);
}
// Every computer must have run the same command at the same time.
const sameRun = { 'number of computers': (run) => run.machine.split('/')[1], '--url': (run) => run.url,
  '--steps': (run) => run.steps.join(','), '--squad-size': (run) => run.squadSize, '--start-at': (run) => run.startAt,
  '--step-hold': (run) => run.stepHoldSeconds, '--duration': (run) => run.durationSeconds,
  '--setup-timeout': (run) => run.setupTimeoutSeconds };
for (const [name, get] of Object.entries(sameRun)) {
  const other = runs.find((run) => get(run) !== get(runs[0]));
  if (other) refuse(`Not the same run: ${name} is ${get(runs[0])} in ${runs[0].file} and ${get(other)} in ${other.file}.`);
}
const machines = runs.map((run) => run.machine);
if (new Set(machines).size !== machines.length) refuse(`The same --machine appears twice (${machines.join(', ')}).`);
const expected = Number(runs[0].machine.split('/')[1]);

const percentile = (sorted, p) => sorted.length ? sorted[Math.min(sorted.length - 1, Math.floor(sorted.length * p))] : null;
const round = (n) => Number.isFinite(n) ? Math.round(n * 10) / 10 : null;

const rows = runs[0].steps.map((target, i) => {
  const parts = runs.map((run) => run.stepResults[i]).filter(Boolean);
  const sum = (key) => parts.reduce((n, part) => n + part[key], 0);
  const acks = parts.flatMap((part) => part.ackSamples).sort((a, b) => a - b);
  const playing = sum('playing');
  // A computer whose step was cut short during setup has no snapshot rate, so it is left out of both numbers.
  const rated = parts.filter((part) => part.playing > 0 && part.snapshotsPerSecond.avg !== null);
  const ratedPlayers = rated.reduce((n, part) => n + part.playing, 0);
  const weighted = rated.reduce((n, part) => n + part.snapshotsPerSecond.avg * part.playing, 0);
  const complete = parts.length === expected && parts.every((part) => part.complete) && playing === target;
  return {
    step: i + 1, status: complete ? 'ok' : 'incomplete', target, computers: parts.length, players: sum('players'), playing, failed: sum('failed'),
    setupSecondsMax: round(Math.max(...parts.map((part) => part.setupSeconds ?? 0))),
    snapshotsMin: round(rated.length ? Math.min(...rated.map((part) => part.snapshotsPerSecond.min)) : NaN), snapshotsAvg: round(ratedPlayers ? weighted / ratedPlayers : NaN),
    inputs: sum('inputs'), bombs: sum('bombs'), acks: acks.length,
    ackP50: percentile(acks, 0.5), ackP95: percentile(acks, 0.95), ackP99: percentile(acks, 0.99), ackMax: acks.at(-1) ?? null
  };
});

const columns = ['step', 'status', 'target', 'computers', 'players', 'playing', 'failed', 'setupSecondsMax', 'snapshotsMin',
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

// On stderr, so --csv output stays a clean table.
const problems = [];
if (runs.length !== expected) problems.push(`${runs.length} of ${expected} computers' files were given`);
for (const run of runs) {
  if (run.setupTimedOut) problems.push(`${run.machine}: setup timed out`);
  if (run.interrupted) problems.push(`${run.machine}: stopped with Ctrl+C`);
  if (run.failed) problems.push(`${run.machine}: ${run.failed} fake players disconnected or got an error`);
}
for (const row of rows) {
  if (row.status !== 'ok') problems.push(`step ${row.step}: incomplete, ${row.playing} of ${row.target} playing, results from ${row.computers} of ${expected} computers`);
}
if (problems.length) {
  console.error(`Not a clean run:\n${problems.map((problem) => `  ${problem}`).join('\n')}`);
  process.exitCode = 1;
}

import { randomUUID } from 'node:crypto';
import { mkdirSync, readFileSync, renameSync, rmSync, writeFileSync } from 'node:fs';
import { dirname } from 'node:path';

export function readGhostConfig(path) {
  try {
    return JSON.parse(readFileSync(path, 'utf8'));
  } catch (error) {
    if (error.code === 'ENOENT') return undefined;
    throw new Error(`Cannot load ghost settings from ${path}`, { cause: error });
  }
}

export function writeGhostConfig(path, config) {
  const temporaryPath = `${path}.${randomUUID()}.tmp`;
  mkdirSync(dirname(path), { recursive: true });
  try {
    // Replace the config only after the complete file is written. Keep both paths on the same filesystem.
    writeFileSync(temporaryPath, `${JSON.stringify(config, null, 2)}\n`, { flag: 'wx', mode: 0o600, flush: true });
    renameSync(temporaryPath, path);
  } catch (error) {
    rmSync(temporaryPath, { force: true });
    throw error;
  }
}

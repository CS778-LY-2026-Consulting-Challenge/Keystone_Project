import { createWriteStream, mkdirSync, mkdtempSync } from 'node:fs';
import { rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { dirname, join, resolve } from 'node:path';
import { finished } from 'node:stream/promises';

export const EVENT_LIMIT = 200;

export class EventLog {
  #events = new Array(EVENT_LIMIT);
  #next = 0;
  #size = 0;
  #stream;
  #done;
  #error;
  #temporaryDirectory;

  constructor(path, onError) {
    if (path === undefined) {
      this.#temporaryDirectory = mkdtempSync(join(tmpdir(), 'keystone-events-'));
      path = join(this.#temporaryDirectory, 'events.jsonl');
    }
    this.path = resolve(path);
    mkdirSync(dirname(this.path), { recursive: true });
    this.#stream = createWriteStream(this.path, { flags: 'a', mode: 0o600 });
    this.#done = finished(this.#stream).catch(error => {
      this.#error = error;
      onError(error);
    });
  }

  record(event) {
    this.#events[this.#next] = event;
    this.#next = (this.#next + 1) % EVENT_LIMIT;
    this.#size = Math.min(this.#size + 1, EVENT_LIMIT);
    if (!this.#stream.destroyed) this.#stream.write(`${JSON.stringify(event)}\n`);
  }

  recent(limit) {
    const count = Math.min(limit, this.#size);
    const start = this.#next - count + EVENT_LIMIT;
    return Array.from({ length: count }, (_, index) => this.#events[(start + index) % EVENT_LIMIT]);
  }

  async flush() {
    if (this.#error) throw this.#error;
    // An empty write completes after the events already queued for the file.
    await new Promise((resolve, reject) => this.#stream.write('', error => error ? reject(error) : resolve()));
  }

  async close() {
    this.#stream.end();
    await this.#done;
    if (this.#temporaryDirectory) {
      await rm(this.#temporaryDirectory, { recursive: true, force: true });
    }
  }
}

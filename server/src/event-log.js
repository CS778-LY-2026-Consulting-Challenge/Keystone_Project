import { createWriteStream, mkdirSync, mkdtempSync } from 'node:fs';
import { rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { dirname, join, resolve } from 'node:path';
import { finished } from 'node:stream/promises';

export const EVENT_LIMIT = 200;
const PERIODIC = new Set(['positions', 'client_sample', 'server_sample']);

class RecentEvents {
  #events = new Array(EVENT_LIMIT);
  #next = 0;
  #size = 0;

  record(event) {
    this.#events[this.#next] = event;
    this.#next = (this.#next + 1) % EVENT_LIMIT;
    this.#size = Math.min(this.#size + 1, EVENT_LIMIT);
  }

  recent(limit) {
    const count = Math.min(limit, this.#size);
    const start = this.#next - count + EVENT_LIMIT;
    return Array.from({ length: count }, (_, index) => this.#events[(start + index) % EVENT_LIMIT]);
  }
}

export class EventLog {
  #events = new RecentEvents();
  #roomEvents = new WeakMap(); // Released when the room is discarded.
  #stream;
  #done;
  #error;
  #temporaryDirectory;
  #skipped = 0;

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

  record(event, room) {
    // Shed periodic samples first if the disk falls behind. Never wait on disk in a game tick.
    const periodic = PERIODIC.has(event.type);
    if (this.#stream.writableLength > 1024 * 1024 && periodic) {
      this.#skipped++;
      return;
    }
    if (this.#skipped) {
      event = { ...event, skippedSamplesBefore: this.#skipped };
      this.#skipped = 0;
    }
    if (!this.#stream.destroyed) this.#stream.write(`${JSON.stringify(event)}\n`);
    // Keep high-volume telemetry in the download without evicting admin events.
    if (periodic || event.type === 'bomb') return;
    this.#events.record(event);
    if (room && event.matchId) {
      let match = this.#roomEvents.get(room);
      if (match?.id !== event.matchId) {
        match = { id: event.matchId, events: new RecentEvents() };
        this.#roomEvents.set(room, match);
      }
      match.events.record(event);
    }
  }

  recent(limit) {
    return this.#events.recent(limit);
  }

  recentForMatch(room, limit) {
    const match = this.#roomEvents.get(room);
    return match && match.id === room.matchId ? match.events.recent(limit) : [];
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

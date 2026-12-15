import { once } from 'node:events';
import { WebSocket } from 'ws';
import { createGameServer } from '../src/server.js';

export async function fixture(t, options = {}) {
  const server = createGameServer({ countdownMs: 150, ...options });
  t.after(() => server.close());
  const address = await server.listen(0);

  async function connect({ ghostDeadline = false, ghosts = false, shortGhostCooldown = false, ...options } = {}) {
    const url = new URL(`ws://127.0.0.1:${address.port}/ws`);
    if (ghosts) url.searchParams.set('ghosts', '1');
    if (shortGhostCooldown) url.searchParams.set('ghostCooldown5s', '1');
    if (ghostDeadline) url.searchParams.set('ghostDeadline', '1');
    const socket = new WebSocket(url, options);
    const messages = [];
    const waiters = new Set();
    socket.on('message', data => {
      const message = JSON.parse(data);
      messages.push(message);
      for (const waiter of waiters) {
        if (!waiter.predicate(message)) continue;
        waiters.delete(waiter);
        clearTimeout(waiter.timer);
        waiter.resolve(message);
      }
    });
    await once(socket, 'open');

    return {
      socket,
      messages,
      send(message) {
        socket.send(JSON.stringify({ v: 0, ...message }));
      },
      wait(predicate, description = 'message') {
        const previous = messages.find(predicate);
        if (previous) return Promise.resolve(previous);
        return new Promise((resolve, reject) => {
          const waiter = { predicate, resolve };
          waiter.timer = setTimeout(() => {
            waiters.delete(waiter);
            reject(new Error(`Timed out waiting for ${description}`));
          }, 10_000);
          waiters.add(waiter);
        });
      }
    };
  }

  return { server, connect, address };
}

export async function joinPair(connect) {
  const a = await connect(), b = await connect();
  a.send({ type: 'create_room', requestId: 1, displayName: 'A' });
  const joined = await a.wait(m => m.type === 'joined', 'host admission');
  b.send({ type: 'join_room', requestId: 1, displayName: 'B', inviteCode: joined.inviteCode });
  const guest = await b.wait(m => m.type === 'joined', 'guest admission');
  await a.wait(m => m.type === 'lobby_state' && m.seatCount === 2, 'two lobby members');
  return { a, b, joined, guest };
}

export async function startPair(a, b) {
  a.send({ type: 'client_ready', ready: true });
  b.send({ type: 'client_ready', ready: true });
  await a.wait(m => m.type === 'lobby_state' && m.seatCount === 2 && m.squadMembers.every(p => p.ready), 'both players ready');
  a.send({ type: 'start_match' });
  return Promise.all([a, b].map(c => c.wait(m => m.type === 'snapshot' && m.tick === 0, 'initial match snapshot')));
}

// Real-time hub: tracks authenticated WebSocket connections per account and
// device and fans events out to them. Events carry only ids, metadata and
// opaque ciphertext — never plaintext.
import { upgrade } from './websocket.js';

const AUTH_TIMEOUT_MS = 10_000;
const HEARTBEAT_MS = 25_000;

export class Hub {
  constructor({ authenticate, onClientMessage, logger, allowedOrigins }) {
    this.authenticate = authenticate; // (token) => { accountId, deviceId, sessionId } | null
    this.onClientMessage = onClientMessage; // (identity, msg) => void
    this.logger = logger;
    this.allowedOrigins = allowedOrigins;
    this.byAccount = new Map(); // accountId -> Set<conn>
    this.heartbeat = setInterval(() => this.beat(), HEARTBEAT_MS);
    this.heartbeat.unref();
  }

  handleUpgrade(req, socket, head) {
    const conn = upgrade(req, socket, head, { allowedOrigins: this.allowedOrigins });
    if (!conn) return;
    const timer = setTimeout(() => conn.close(4001, 'auth timeout'), AUTH_TIMEOUT_MS);
    timer.unref();
    conn.on('message', (text) => {
      let msg;
      try {
        msg = JSON.parse(text);
      } catch {
        return conn.close(1007, 'invalid json');
      }
      if (!conn.identity) {
        if (msg?.type !== 'auth' || typeof msg.token !== 'string') return conn.close(4001, 'auth required');
        const identity = this.authenticate(msg.token);
        if (!identity) return conn.close(4003, 'invalid session');
        clearTimeout(timer);
        conn.identity = identity;
        this.add(conn);
        conn.send({ type: 'ready', accountId: identity.accountId, deviceId: identity.deviceId });
        return;
      }
      if (msg?.type === 'ping') return conn.send({ type: 'pong', t: Date.now() });
      try {
        this.onClientMessage(conn.identity, msg);
      } catch (e) {
        conn.send({ type: 'error', code: e.code || 'bad_message' });
      }
    });
    conn.on('close', () => {
      clearTimeout(timer);
      this.remove(conn);
    });
  }

  add(conn) {
    const { accountId } = conn.identity;
    let set = this.byAccount.get(accountId);
    if (!set) this.byAccount.set(accountId, (set = new Set()));
    set.add(conn);
  }

  remove(conn) {
    if (!conn.identity) return;
    const set = this.byAccount.get(conn.identity.accountId);
    if (!set) return;
    set.delete(conn);
    if (set.size === 0) this.byAccount.delete(conn.identity.accountId);
  }

  isOnline(accountId) {
    return this.byAccount.has(accountId);
  }

  /** Sends an event to every connected device of the given accounts. */
  emit(accountIds, event, data, { exceptDeviceId = null } = {}) {
    const frame = JSON.stringify({ type: 'event', event, data });
    for (const id of new Set(accountIds)) {
      const set = this.byAccount.get(id);
      if (!set) continue;
      for (const conn of set) {
        if (exceptDeviceId && conn.identity.deviceId === exceptDeviceId) continue;
        conn.send(frame);
      }
    }
  }

  emitToDevice(accountId, deviceId, event, data) {
    const set = this.byAccount.get(accountId);
    if (!set) return;
    const frame = JSON.stringify({ type: 'event', event, data });
    for (const conn of set) if (conn.identity.deviceId === deviceId) conn.send(frame);
  }

  /** Closes connections for revoked sessions or devices. */
  disconnect({ accountId, sessionId = null, deviceId = null }) {
    const set = this.byAccount.get(accountId);
    if (!set) return;
    for (const conn of [...set]) {
      const match =
        (!sessionId && !deviceId) ||
        (sessionId && conn.identity.sessionId === sessionId) ||
        (deviceId && conn.identity.deviceId === deviceId);
      if (match) conn.close(4003, 'session revoked');
    }
  }

  beat() {
    const cutoff = Date.now() - HEARTBEAT_MS * 2.5;
    for (const set of this.byAccount.values()) {
      for (const conn of set) {
        if (conn.lastPong < cutoff) conn.close(1001, 'heartbeat timeout');
        else conn.ping();
      }
    }
  }

  close() {
    clearInterval(this.heartbeat);
    for (const set of this.byAccount.values()) for (const conn of set) conn.close(1001, 'server shutdown');
  }
}

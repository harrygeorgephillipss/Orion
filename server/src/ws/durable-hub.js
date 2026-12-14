// Realtime fan-out over a Durable Object's hibernatable WebSockets
// (Cloudflare). Who a socket belongs to is stored on the socket itself
// (serializeAttachment), so it survives the object hibernating between
// messages. Same interface as Hub in hub.js.
export class DurableHub {
  constructor(state) {
    this.state = state;
  }

  static identityOf(ws) {
    try {
      return ws.deserializeAttachment()?.identity || null;
    } catch {
      return null;
    }
  }

  static send(ws, frame) {
    try {
      ws.send(frame);
    } catch {
      // Closing or closed; the close handler cleans up.
    }
  }

  /** [ws, identity] for every signed-in socket. */
  connections() {
    const out = [];
    for (const ws of this.state.getWebSockets()) {
      const id = DurableHub.identityOf(ws);
      if (id) out.push([ws, id]);
    }
    return out;
  }

  isOnline(accountId) {
    return this.connections().some(([, id]) => id.accountId === accountId);
  }

  emit(accountIds, event, data, { exceptDeviceId = null } = {}) {
    const ids = new Set(accountIds);
    if (ids.size === 0) return;
    const frame = JSON.stringify({ type: 'event', event, data });
    for (const [ws, id] of this.connections()) {
      if (!ids.has(id.accountId)) continue;
      if (exceptDeviceId && id.deviceId === exceptDeviceId) continue;
      DurableHub.send(ws, frame);
    }
  }

  emitToDevice(accountId, deviceId, event, data) {
    const frame = JSON.stringify({ type: 'event', event, data });
    for (const [ws, id] of this.connections()) {
      if (id.accountId === accountId && id.deviceId === deviceId) DurableHub.send(ws, frame);
    }
  }

  disconnect({ accountId, sessionId = null, deviceId = null }) {
    for (const [ws, id] of this.connections()) {
      if (id.accountId !== accountId) continue;
      const match = (!sessionId && !deviceId) || (sessionId && id.sessionId === sessionId) || (deviceId && id.deviceId === deviceId);
      if (match) {
        try {
          ws.close(4003, 'session revoked');
        } catch {
          // already closed
        }
      }
    }
  }

  close() {}
}

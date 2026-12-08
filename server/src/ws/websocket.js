// Minimal RFC 6455 WebSocket server connection (text + control frames).
// Kept dependency-free for this milestone; covered by tests that connect with
// Node's built-in (undici) WebSocket client. Swap for the `ws` package if
// permessage-deflate or binary streaming is ever needed.
import crypto from 'node:crypto';
import { EventEmitter } from 'node:events';

const GUID = '258EAFA5-E914-47DA-95CA-C5AB0DC85B11';
const MAX_MESSAGE = 64 * 1024;

export function acceptKey(key) {
  return crypto.createHash('sha1').update(key + GUID).digest('base64');
}

/** Completes the HTTP upgrade. Returns a WsConnection or null (socket already rejected). */
export function upgrade(req, socket, head, { allowedOrigins = null } = {}) {
  const key = req.headers['sec-websocket-key'];
  const version = req.headers['sec-websocket-version'];
  const upgradeHeader = String(req.headers.upgrade || '').toLowerCase();
  const reject = (status, text) => {
    socket.end(`HTTP/1.1 ${status} ${text}\r\nConnection: close\r\nContent-Length: 0\r\n\r\n`);
    return null;
  };
  if (req.method !== 'GET' || upgradeHeader !== 'websocket' || !key || version !== '13') {
    return reject(400, 'Bad Request');
  }
  if (!/^[A-Za-z0-9+/]{22}==$/.test(key)) return reject(400, 'Bad Request');
  const origin = req.headers.origin;
  if (origin && allowedOrigins && !allowedOrigins.includes(origin)) return reject(403, 'Forbidden');

  socket.write(
    'HTTP/1.1 101 Switching Protocols\r\n' +
      'Upgrade: websocket\r\n' +
      'Connection: Upgrade\r\n' +
      `Sec-WebSocket-Accept: ${acceptKey(key)}\r\n\r\n`,
  );
  socket.setNoDelay(true);
  const conn = new WsConnection(socket);
  if (head && head.length) conn.onData(head);
  return conn;
}

export class WsConnection extends EventEmitter {
  constructor(socket) {
    super();
    this.socket = socket;
    this.buffer = Buffer.alloc(0);
    this.fragments = [];
    this.fragmentOpcode = 0;
    this.closed = false;
    this.lastPong = Date.now();
    socket.on('data', (d) => this.onData(d));
    socket.on('close', () => this.finish(1006));
    socket.on('error', () => this.finish(1006));
  }

  onData(chunk) {
    this.buffer = this.buffer.length ? Buffer.concat([this.buffer, chunk]) : chunk;
    try {
      while (this.parseFrame());
    } catch (e) {
      this.close(e.closeCode || 1002, e.message.slice(0, 60));
    }
  }

  parseFrame() {
    const buf = this.buffer;
    if (buf.length < 2) return false;
    const fin = (buf[0] & 0x80) !== 0;
    const rsv = buf[0] & 0x70;
    const opcode = buf[0] & 0x0f;
    const masked = (buf[1] & 0x80) !== 0;
    let len = buf[1] & 0x7f;
    let offset = 2;
    if (rsv) throw protocolError('reserved bits set');
    if (!masked) throw protocolError('client frames must be masked');
    if (len === 126) {
      if (buf.length < 4) return false;
      len = buf.readUInt16BE(2);
      offset = 4;
    } else if (len === 127) {
      if (buf.length < 10) return false;
      const big = buf.readBigUInt64BE(2);
      if (big > BigInt(MAX_MESSAGE)) throw protocolError('frame too large', 1009);
      len = Number(big);
      offset = 10;
    }
    if (len > MAX_MESSAGE) throw protocolError('frame too large', 1009);
    if (buf.length < offset + 4 + len) return false;
    const mask = buf.subarray(offset, offset + 4);
    offset += 4;
    const payload = Buffer.allocUnsafe(len);
    for (let i = 0; i < len; i++) payload[i] = buf[offset + i] ^ mask[i & 3];
    this.buffer = buf.subarray(offset + len);

    if (opcode >= 0x8) {
      if (!fin || len > 125) throw protocolError('invalid control frame');
      this.handleControl(opcode, payload);
      return true;
    }
    if (opcode === 0x0) {
      if (!this.fragmentOpcode) throw protocolError('unexpected continuation');
      this.fragments.push(payload);
    } else if (opcode === 0x1 || opcode === 0x2) {
      if (this.fragmentOpcode) throw protocolError('expected continuation');
      this.fragmentOpcode = opcode;
      this.fragments = [payload];
    } else {
      throw protocolError('unknown opcode');
    }
    const total = this.fragments.reduce((n, f) => n + f.length, 0);
    if (total > MAX_MESSAGE) throw protocolError('message too large', 1009);
    if (fin) {
      const data = Buffer.concat(this.fragments);
      const op = this.fragmentOpcode;
      this.fragments = [];
      this.fragmentOpcode = 0;
      if (op === 0x1) {
        let text;
        try {
          text = new TextDecoder('utf-8', { fatal: true }).decode(data);
        } catch {
          throw protocolError('invalid utf-8', 1007);
        }
        this.emit('message', text);
      } else {
        this.close(1003, 'binary not supported');
      }
    }
    return true;
  }

  handleControl(opcode, payload) {
    if (opcode === 0x8) {
      const code = payload.length >= 2 ? payload.readUInt16BE(0) : 1000;
      this.close(code >= 1000 && code < 5000 ? code : 1000);
    } else if (opcode === 0x9) {
      this.writeFrame(0xa, payload);
    } else if (opcode === 0xa) {
      this.lastPong = Date.now();
    }
  }

  writeFrame(opcode, payload) {
    if (this.closed || this.socket.destroyed) return;
    const len = payload.length;
    let header;
    if (len < 126) {
      header = Buffer.from([0x80 | opcode, len]);
    } else if (len < 65536) {
      header = Buffer.alloc(4);
      header[0] = 0x80 | opcode;
      header[1] = 126;
      header.writeUInt16BE(len, 2);
    } else {
      header = Buffer.alloc(10);
      header[0] = 0x80 | opcode;
      header[1] = 127;
      header.writeBigUInt64BE(BigInt(len), 2);
    }
    this.socket.write(Buffer.concat([header, payload]));
  }

  send(obj) {
    this.writeFrame(0x1, Buffer.from(typeof obj === 'string' ? obj : JSON.stringify(obj)));
  }

  ping() {
    this.writeFrame(0x9, Buffer.alloc(0));
  }

  close(code = 1000, reason = '') {
    if (this.closed) return;
    const r = Buffer.from(reason);
    const payload = Buffer.alloc(2 + r.length);
    payload.writeUInt16BE(code, 0);
    r.copy(payload, 2);
    this.writeFrame(0x8, payload);
    this.closed = true;
    this.socket.end();
    setTimeout(() => this.socket.destroy(), 1000).unref();
    this.emit('close', code);
  }

  finish(code) {
    if (this.closed) return;
    this.closed = true;
    this.emit('close', code);
  }
}

function protocolError(message, closeCode = 1002) {
  const e = new Error(message);
  e.closeCode = closeCode;
  return e;
}

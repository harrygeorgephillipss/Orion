// Minimal CBOR (RFC 8949) decoder, sufficient for WebAuthn attestation objects
// and COSE keys. Definite-length items only; maps decode to Map so that
// integer COSE labels are preserved.

export class CborError extends Error {
  constructor(message) {
    super(message);
    this.code = 'bad_cbor';
  }
}

const MAX_DEPTH = 16;

export function decodeCbor(buf) {
  const { value, offset } = decodeItem(Buffer.from(buf), 0, 0);
  if (offset !== buf.length) throw new CborError('trailing bytes after CBOR item');
  return value;
}

/** Decodes the first item and reports how many bytes it used. */
export function decodeCborPrefix(buf, start = 0) {
  return decodeItem(Buffer.from(buf), start, 0);
}

function need(buf, offset, n) {
  if (offset + n > buf.length) throw new CborError('unexpected end of CBOR data');
}

function readLength(buf, offset, info) {
  if (info < 24) return { len: info, offset };
  if (info === 24) { need(buf, offset, 1); return { len: buf.readUInt8(offset), offset: offset + 1 }; }
  if (info === 25) { need(buf, offset, 2); return { len: buf.readUInt16BE(offset), offset: offset + 2 }; }
  if (info === 26) { need(buf, offset, 4); return { len: buf.readUInt32BE(offset), offset: offset + 4 }; }
  if (info === 27) {
    need(buf, offset, 8);
    const big = buf.readBigUInt64BE(offset);
    if (big > BigInt(Number.MAX_SAFE_INTEGER)) throw new CborError('CBOR integer too large');
    return { len: Number(big), offset: offset + 8 };
  }
  throw new CborError('indefinite or reserved length not supported');
}

function decodeItem(buf, offset, depth) {
  if (depth > MAX_DEPTH) throw new CborError('CBOR nesting too deep');
  need(buf, offset, 1);
  const initial = buf.readUInt8(offset);
  offset += 1;
  const major = initial >> 5;
  const info = initial & 0x1f;

  switch (major) {
    case 0: {
      const r = readLength(buf, offset, info);
      return { value: r.len, offset: r.offset };
    }
    case 1: {
      const r = readLength(buf, offset, info);
      return { value: -1 - r.len, offset: r.offset };
    }
    case 2: {
      const r = readLength(buf, offset, info);
      need(buf, r.offset, r.len);
      return { value: Buffer.from(buf.subarray(r.offset, r.offset + r.len)), offset: r.offset + r.len };
    }
    case 3: {
      const r = readLength(buf, offset, info);
      need(buf, r.offset, r.len);
      const text = new TextDecoder('utf-8', { fatal: true }).decode(buf.subarray(r.offset, r.offset + r.len));
      return { value: text, offset: r.offset + r.len };
    }
    case 4: {
      const r = readLength(buf, offset, info);
      if (r.len > 1024) throw new CborError('CBOR array too long');
      const arr = [];
      let o = r.offset;
      for (let i = 0; i < r.len; i++) {
        const item = decodeItem(buf, o, depth + 1);
        arr.push(item.value);
        o = item.offset;
      }
      return { value: arr, offset: o };
    }
    case 5: {
      const r = readLength(buf, offset, info);
      if (r.len > 1024) throw new CborError('CBOR map too long');
      const map = new Map();
      let o = r.offset;
      for (let i = 0; i < r.len; i++) {
        const k = decodeItem(buf, o, depth + 1);
        const v = decodeItem(buf, k.offset, depth + 1);
        if (map.has(k.value)) throw new CborError('duplicate CBOR map key');
        map.set(k.value, v.value);
        o = v.offset;
      }
      return { value: map, offset: o };
    }
    case 6: {
      const r = readLength(buf, offset, info);
      return decodeItem(buf, r.offset, depth + 1); // tags are ignored
    }
    case 7: {
      if (info === 20) return { value: false, offset };
      if (info === 21) return { value: true, offset };
      if (info === 22) return { value: null, offset };
      if (info === 23) return { value: undefined, offset };
      if (info === 25) { need(buf, offset, 2); return { value: halfToFloat(buf.readUInt16BE(offset)), offset: offset + 2 }; }
      if (info === 26) { need(buf, offset, 4); return { value: buf.readFloatBE(offset), offset: offset + 4 }; }
      if (info === 27) { need(buf, offset, 8); return { value: buf.readDoubleBE(offset), offset: offset + 8 }; }
      throw new CborError('unsupported CBOR simple value');
    }
    default:
      throw new CborError('unknown CBOR major type');
  }
}

function halfToFloat(h) {
  const exp = (h >> 10) & 0x1f;
  const mant = h & 0x3ff;
  const sign = h & 0x8000 ? -1 : 1;
  if (exp === 0) return sign * 2 ** -14 * (mant / 1024);
  if (exp === 31) return mant ? NaN : sign * Infinity;
  return sign * 2 ** (exp - 15) * (1 + mant / 1024);
}

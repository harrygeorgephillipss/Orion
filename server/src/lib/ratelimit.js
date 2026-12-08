// In-memory token-bucket rate limiter. Suitable for a single instance; a
// multi-instance deployment should move buckets to Redis (see docs/ROADMAP.md).
import { tooMany } from './errors.js';

export class RateLimiter {
  constructor({ now = () => Date.now(), scale = 1 } = {}) {
    this.scale = scale;
    this.buckets = new Map();
    this.now = now;
    this.lastSweep = now();
  }

  /** Consumes one token from `key`; `limit` tokens refill evenly over `windowMs`. */
  hit(key, baseLimit, windowMs) {
    const limit = Math.max(1, Math.ceil(baseLimit * this.scale));
    const t = this.now();
    if (t - this.lastSweep > 60_000) this.sweep(t);
    let b = this.buckets.get(key);
    if (!b) {
      b = { tokens: limit, updated: t, limit, windowMs };
      this.buckets.set(key, b);
    }
    const refill = ((t - b.updated) / windowMs) * limit;
    b.tokens = Math.min(limit, b.tokens + refill);
    b.updated = t;
    if (b.tokens < 1) {
      const retryAfterSec = Math.ceil(((1 - b.tokens) * windowMs) / limit / 1000);
      throw tooMany(retryAfterSec);
    }
    b.tokens -= 1;
  }

  sweep(t) {
    this.lastSweep = t;
    for (const [k, b] of this.buckets) {
      if (t - b.updated > b.windowMs) this.buckets.delete(k);
    }
  }
}

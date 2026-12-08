# ADR 0004 — One server process with SQLite

**Status:** accepted for the testing phase

## Context

The first deployments are small test servers with a handful of people,
managed without a desktop computer. Simplicity and zero dependencies matter
more than horizontal scale.

## Decision

Run **one Node.js process** with `node:sqlite` (WAL mode) and media files on
local disk. Because `node:sqlite` is synchronous, a transaction without
`await` can't interleave with another request, which gives message ordering,
one-Commit-per-epoch and idempotent sends without locks.

## Consequences

- No database server to run, nothing to install, fast tests (in-memory DB).
- Needs a **persistent disk**: on hosts with ephemeral storage (Render's free
  plan) data is lost on every restart.
- Exactly one instance. Rate limits and WebSocket fan-out live in memory, so
  a second instance would split them.
- Moving on means Postgres for data, Redis (or similar) for rate limits and
  event fan-out, and object storage for media. The data access layer is
  small enough to port when that day comes.

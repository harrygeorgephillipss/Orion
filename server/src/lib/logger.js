// Structured JSON logging. By design this never receives request bodies,
// tokens or message payloads: callers pass only route templates and ids.
const LEVELS = { debug: 10, info: 20, warn: 30, error: 40, silent: 100 };

export function createLogger(level = 'info') {
  const threshold = LEVELS[level] ?? LEVELS.info;
  const emit = (lvl, msg, fields) => {
    if (LEVELS[lvl] < threshold) return;
    const line = JSON.stringify({ t: new Date().toISOString(), lvl, msg, ...fields });
    // Node writes to stdout/stderr; the Cloudflare runtime collects console output.
    const out = globalThis.process?.stdout?.write ? (lvl === 'error' || lvl === 'warn' ? process.stderr : process.stdout) : null;
    if (out) out.write(line + '\n');
    else if (lvl === 'error' || lvl === 'warn') console.error(line);
    else console.log(line);
  };
  return {
    debug: (m, f) => emit('debug', m, f),
    info: (m, f) => emit('info', m, f),
    warn: (m, f) => emit('warn', m, f),
    error: (m, f) => emit('error', m, f),
  };
}

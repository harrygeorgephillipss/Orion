import { loadConfig } from './config.js';
import { createApp } from './app.js';
import { createLogger } from './lib/logger.js';

const config = loadConfig();
const logger = createLogger(config.logLevel);
const app = createApp(config, { logger });
app.startRetention();
const addr = await app.listen();
logger.info('episto_server_started', {
  port: addr.port,
  rpId: config.rpId,
  origins: config.origins,
  devPlaintext: config.allowDevPlaintext,
  calling: !!config.livekit.apiKey,
});

const shutdown = async (signal) => {
  logger.info('shutting_down', { signal });
  await app.close();
  process.exit(0);
};
process.on('SIGINT', () => shutdown('SIGINT'));
process.on('SIGTERM', () => shutdown('SIGTERM'));

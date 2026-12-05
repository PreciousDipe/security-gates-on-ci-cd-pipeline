const { Pool } = require('pg');
const { createClient } = require('redis');
const { createApp } = require('./app');

const required = (name) => {
  const value = process.env[name];
  if (!value) throw new Error(`Missing required environment variable ${name}`);
  return value;
};

const PORT = Number(required('PORT'));
const db = new Pool({ max: 10 });
db.on('error', (err) => console.error(`PostgreSQL pool error: ${err.message}`));
const cache = createClient({ url: required('REDIS_URL') });
cache.on('error', (err) => console.error(`Redis error: ${err.message}`));

const app = createApp({
  db,
  cache,
  cacheTtlSeconds: Number(required('CACHE_TTL_SECONDS')),
  version: process.env.APP_VERSION || 'dev',
  rateLimitPerMinute: Number(process.env.RATE_LIMIT_PER_MINUTE || 3000),
});

const start = async () => {
  await cache.connect();
  const server = app.listen(PORT, () => console.log(`product-service listening on port ${PORT}`));

  const shutdown = (signal) => {
    console.log(`${signal} received, shutting down`);
    server.close(async () => {
      await Promise.allSettled([db.end(), cache.close()]);
      process.exit(0);
    });
    setTimeout(() => process.exit(1), 10000).unref();
  };
  process.on('SIGTERM', shutdown);
  process.on('SIGINT', shutdown);
};

start().catch((err) => {
  console.error(`Startup failed: ${err.message}`);
  process.exit(1);
});

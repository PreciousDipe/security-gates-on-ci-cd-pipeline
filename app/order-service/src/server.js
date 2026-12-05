const { Pool } = require('pg');
const { createApp } = require('./app');
const { createProductClient } = require('./product-client');

const required = (name) => {
  const value = process.env[name];
  if (!value) throw new Error(`Missing required environment variable ${name}`);
  return value;
};

const PORT = Number(required('PORT'));
const db = new Pool({ max: 10 });
db.on('error', (err) => console.error(`PostgreSQL pool error: ${err.message}`));

const app = createApp({
  db,
  getProduct: createProductClient(required('PRODUCT_SERVICE_URL')),
  version: process.env.APP_VERSION || 'dev',
  rateLimitPerMinute: Number(process.env.RATE_LIMIT_PER_MINUTE || 3000),
});

const server = app.listen(PORT, () => console.log(`order-service listening on port ${PORT}`));

const shutdown = (signal) => {
  console.log(`${signal} received, shutting down`);
  server.close(async () => {
    await db.end().catch(() => {});
    process.exit(0);
  });
  setTimeout(() => process.exit(1), 10000).unref();
};
process.on('SIGTERM', shutdown);
process.on('SIGINT', shutdown);

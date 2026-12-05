const express = require('express');
const { rateLimit } = require('express-rate-limit');

const CACHE_KEY = 'products:all';

const parseId = (value) => {
  const id = Number(value);
  return Number.isInteger(id) && id > 0 ? id : null;
};

function createApp({ db, cache, cacheTtlSeconds, version = 'dev', rateLimitPerMinute = 3000, logger = console }) {
  const app = express();
  app.disable('x-powered-by');
  app.set('trust proxy', 1);

  app.use((req, res, next) => {
    res.set('X-App-Version', version);
    next();
  });

  app.get('/healthz', async (req, res) => {
    try {
      await Promise.all([db.query('SELECT 1'), cache.ping()]);
      res.json({ status: 'ok', version });
    } catch (err) {
      logger.error(`Health check failed: ${err.message}`);
      res.status(503).json({ status: 'unavailable' });
    }
  });

  app.use(
    rateLimit({
      windowMs: 60_000,
      limit: rateLimitPerMinute,
      standardHeaders: 'draft-8',
      legacyHeaders: false,
    }),
  );
  app.use(express.json({ limit: '100kb' }));

  app.get('/products', async (req, res, next) => {
    try {
      const cached = await cache.get(CACHE_KEY);
      if (cached) return res.json({ source: 'cache', version, products: JSON.parse(cached) });

      const { rows } = await db.query('SELECT id, name, price FROM products ORDER BY id');
      await cache.set(CACHE_KEY, JSON.stringify(rows), { EX: cacheTtlSeconds });
      res.json({ source: 'database', version, products: rows });
    } catch (err) {
      next(err);
    }
  });

  app.get('/products/:id', async (req, res, next) => {
    const id = parseId(req.params.id);
    if (id === null) return res.status(400).json({ error: 'Product id must be a positive integer' });
    try {
      const { rows } = await db.query('SELECT id, name, price FROM products WHERE id = $1', [id]);
      if (rows.length === 0) return res.status(404).json({ error: 'Product not found' });
      res.json(rows[0]);
    } catch (err) {
      next(err);
    }
  });

  app.post('/products', async (req, res, next) => {
    const { name, price } = req.body || {};
    if (typeof name !== 'string' || !name.trim() || !(Number(price) > 0)) {
      return res.status(400).json({ error: 'name (string) and price (> 0) are required' });
    }
    try {
      const { rows } = await db.query('INSERT INTO products (name, price) VALUES ($1, $2) RETURNING id, name, price', [
        name.trim(),
        Number(price),
      ]);
      await cache.del(CACHE_KEY);
      res.status(201).json(rows[0]);
    } catch (err) {
      next(err);
    }
  });

  app.use((err, req, res, _next) => {
    if (err.status >= 400 && err.status < 500) {
      return res.status(err.status).json({ error: 'Invalid request' });
    }
    logger.error(err);
    res.status(500).json({ error: 'Internal server error' });
  });

  return app;
}

module.exports = { createApp, CACHE_KEY };

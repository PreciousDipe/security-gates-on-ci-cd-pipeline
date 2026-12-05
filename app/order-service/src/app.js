const express = require('express');
const { rateLimit } = require('express-rate-limit');
const { UpstreamError } = require('./product-client');

const NEXT_STATUSES = {
  pending: ['paid', 'cancelled'],
  paid: ['delivered', 'cancelled'],
  delivered: [],
  cancelled: [],
};

const parseId = (value) => {
  const id = Number(value);
  return Number.isInteger(id) && id > 0 ? id : null;
};

function createApp({ db, getProduct, version = 'dev', rateLimitPerMinute = 3000, logger = console }) {
  const app = express();
  app.disable('x-powered-by');
  app.set('trust proxy', 1);

  app.use((req, res, next) => {
    res.set('X-App-Version', version);
    next();
  });

  app.get('/healthz', async (req, res) => {
    try {
      await db.query('SELECT 1');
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

  app.get('/orders', async (req, res, next) => {
    try {
      const { rows } = await db.query('SELECT * FROM orders ORDER BY id DESC LIMIT 100');
      res.json({ orders: rows });
    } catch (err) {
      next(err);
    }
  });

  app.get('/orders/:id', async (req, res, next) => {
    const id = parseId(req.params.id);
    if (id === null) return res.status(400).json({ error: 'Order id must be a positive integer' });
    try {
      const { rows } = await db.query('SELECT * FROM orders WHERE id = $1', [id]);
      if (rows.length === 0) return res.status(404).json({ error: 'Order not found' });
      res.json(rows[0]);
    } catch (err) {
      next(err);
    }
  });

  app.post('/orders', async (req, res, next) => {
    const productId = parseId(req.body?.productId);
    const quantity = parseId(req.body?.quantity);
    if (productId === null || quantity === null) {
      return res.status(400).json({ error: 'productId and quantity (integer >= 1) are required' });
    }
    try {
      const product = await getProduct(productId);
      if (!product) return res.status(400).json({ error: `Product ${productId} does not exist` });

      const { rows } = await db.query(
        `INSERT INTO orders (product_id, product_name, quantity, total_price)
         VALUES ($1, $2, $3, $4) RETURNING *`,
        [product.id, product.name, quantity, Number(product.price) * quantity],
      );
      res.status(201).json(rows[0]);
    } catch (err) {
      if (err instanceof UpstreamError) {
        logger.error(err.message);
        return res.status(502).json({ error: 'Product service unavailable' });
      }
      next(err);
    }
  });

  app.patch('/orders/:id', async (req, res, next) => {
    const id = parseId(req.params.id);
    if (id === null) return res.status(400).json({ error: 'Order id must be a positive integer' });
    const status = req.body?.status;
    if (typeof status !== 'string' || !Object.hasOwn(NEXT_STATUSES, status)) {
      return res.status(400).json({ error: `status must be one of: ${Object.keys(NEXT_STATUSES).join(', ')}` });
    }
    const allowedFrom = Object.keys(NEXT_STATUSES).filter((from) => NEXT_STATUSES[from].includes(status));
    try {
      const { rows } = await db.query(
        `UPDATE orders SET status = $2, updated_at = now()
         WHERE id = $1 AND status = ANY($3) RETURNING *`,
        [id, status, allowedFrom],
      );
      if (rows.length > 0) return res.json(rows[0]);

      const current = await db.query('SELECT status FROM orders WHERE id = $1', [id]);
      if (current.rows.length === 0) return res.status(404).json({ error: 'Order not found' });
      res.status(409).json({ error: `A ${current.rows[0].status} order can't be marked ${status}` });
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

module.exports = { createApp, NEXT_STATUSES };

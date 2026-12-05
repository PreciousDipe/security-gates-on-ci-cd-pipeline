const { test, describe } = require('node:test');
const assert = require('node:assert/strict');
const request = require('supertest');
const { createApp } = require('../src/app');
const { UpstreamError } = require('../src/product-client');

const MAIZE = { id: 1, name: 'Maize seed 10kg', price: '15000.00' };

function fakeDb(handler) {
  const calls = [];
  return {
    calls,
    async query(sql, params) {
      calls.push({ sql, params });
      return handler(sql, params, calls.length);
    },
  };
}

const silent = { error() {} };
const build = (overrides = {}) =>
  createApp({
    db: fakeDb(() => ({ rows: [] })),
    getProduct: async (id) => (id === MAIZE.id ? MAIZE : null),
    version: 'abc123',
    logger: silent,
    ...overrides,
  });

describe('reading orders', () => {
  test('GET /orders lists the newest orders', async () => {
    const db = fakeDb(() => ({ rows: [{ id: 2 }, { id: 1 }] }));
    const res = await request(build({ db })).get('/orders');
    assert.equal(res.status, 200);
    assert.deepEqual(res.body.orders, [{ id: 2 }, { id: 1 }]);
    assert.match(db.calls[0].sql, /ORDER BY id DESC LIMIT 100/);
  });

  test('GET /orders returns 500 when the database fails', async () => {
    const db = fakeDb(() => {
      throw new Error('down');
    });
    const res = await request(build({ db })).get('/orders');
    assert.equal(res.status, 500);
    assert.deepEqual(res.body, { error: 'Internal server error' });
  });

  test('GET /orders/:id returns the order', async () => {
    const db = fakeDb(() => ({ rows: [{ id: 7, status: 'pending' }] }));
    const res = await request(build({ db })).get('/orders/7');
    assert.equal(res.status, 200);
    assert.deepEqual(db.calls[0].params, [7]);
  });

  test('GET /orders/:id returns 404 for a missing order', async () => {
    const res = await request(build()).get('/orders/9999');
    assert.equal(res.status, 404);
  });

  test('GET /orders/:id rejects a non-integer id', async () => {
    const res = await request(build()).get('/orders/abc');
    assert.equal(res.status, 400);
  });

  test('GET /orders/:id returns 500 when the database fails', async () => {
    const db = fakeDb(() => {
      throw new Error('down');
    });
    const res = await request(build({ db })).get('/orders/1');
    assert.equal(res.status, 500);
  });
});

describe('POST /orders', () => {
  test('prices the order from product-service, never from the client', async () => {
    const db = fakeDb((sql, params) => ({
      rows: [{ id: 1, product_id: params[0], product_name: params[1], quantity: params[2], total_price: params[3] }],
    }));
    const res = await request(build({ db })).post('/orders').send({ productId: 1, quantity: 2, total_price: 1 });
    assert.equal(res.status, 201);
    assert.equal(res.body.total_price, 30000);
    assert.equal(res.body.product_name, 'Maize seed 10kg');
  });

  for (const body of [
    {},
    { productId: 1 },
    { productId: 1, quantity: 0 },
    { productId: 'x', quantity: 1 },
    { productId: 1, quantity: 1.5 },
  ]) {
    test(`rejects invalid body ${JSON.stringify(body)}`, async () => {
      const res = await request(build()).post('/orders').send(body);
      assert.equal(res.status, 400);
    });
  }

  test('rejects an unknown product with 400', async () => {
    const res = await request(build()).post('/orders').send({ productId: 99, quantity: 1 });
    assert.equal(res.status, 400);
    assert.match(res.body.error, /does not exist/);
  });

  test('returns 502 when product-service is unavailable', async () => {
    const getProduct = async () => {
      throw new UpstreamError('timeout');
    };
    const res = await request(build({ getProduct })).post('/orders').send({ productId: 1, quantity: 1 });
    assert.equal(res.status, 502);
  });

  test('returns 500 when the insert fails', async () => {
    const db = fakeDb(() => {
      throw new Error('disk full');
    });
    const res = await request(build({ db })).post('/orders').send({ productId: 1, quantity: 1 });
    assert.equal(res.status, 500);
  });

  test('rejects malformed JSON with 400', async () => {
    const res = await request(build()).post('/orders').set('Content-Type', 'application/json').send('{bad');
    assert.equal(res.status, 400);
    assert.deepEqual(res.body, { error: 'Invalid request' });
  });
});

describe('PATCH /orders/:id', () => {
  test('moves an order forward along the allowed path', async () => {
    const db = fakeDb((sql, params) => ({ rows: [{ id: params[0], status: params[1] }] }));
    const res = await request(build({ db })).patch('/orders/3').send({ status: 'paid' });
    assert.equal(res.status, 200);
    assert.equal(res.body.status, 'paid');
    assert.deepEqual(db.calls[0].params, [3, 'paid', ['pending']]);
  });

  test('returns 409 for a transition that is not allowed', async () => {
    const db = fakeDb((sql, params, n) => (n === 1 ? { rows: [] } : { rows: [{ status: 'delivered' }] }));
    const res = await request(build({ db })).patch('/orders/3').send({ status: 'cancelled' });
    assert.equal(res.status, 409);
    assert.match(res.body.error, /delivered order can't be marked cancelled/);
  });

  test('returns 404 when the order does not exist', async () => {
    const res = await request(build()).patch('/orders/3').send({ status: 'paid' });
    assert.equal(res.status, 404);
  });

  for (const status of ['shipped', '__proto__', 42, undefined]) {
    test(`rejects unknown status ${String(status)}`, async () => {
      const res = await request(build()).patch('/orders/3').send({ status });
      assert.equal(res.status, 400);
    });
  }

  test('rejects a non-integer id', async () => {
    const res = await request(build()).patch('/orders/x').send({ status: 'paid' });
    assert.equal(res.status, 400);
  });

  test('returns 500 when the update fails', async () => {
    const db = fakeDb(() => {
      throw new Error('deadlock');
    });
    const res = await request(build({ db })).patch('/orders/3').send({ status: 'paid' });
    assert.equal(res.status, 500);
  });
});

describe('operational behaviour', () => {
  test('healthz reports ok with the running version', async () => {
    const res = await request(build()).get('/healthz');
    assert.deepEqual(res.body, { status: 'ok', version: 'abc123' });
  });

  test('healthz returns 503 without details when PostgreSQL is down', async () => {
    const db = fakeDb(() => {
      throw new Error('password authentication failed for user platform');
    });
    const res = await request(build({ db })).get('/healthz');
    assert.equal(res.status, 503);
    assert.deepEqual(res.body, { status: 'unavailable' });
  });

  test('every response carries X-App-Version and no X-Powered-By', async () => {
    const res = await request(build()).get('/orders');
    assert.equal(res.headers['x-app-version'], 'abc123');
    assert.equal(res.headers['x-powered-by'], undefined);
  });

  test('rate limits clients but never the health probe', async () => {
    const app = build({ rateLimitPerMinute: 1 });
    await request(app).get('/orders').expect(200);
    await request(app).get('/orders').expect(429);
    await request(app).get('/healthz').expect(200);
  });
});

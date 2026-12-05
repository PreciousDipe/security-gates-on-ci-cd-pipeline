const { test, describe } = require('node:test');
const assert = require('node:assert/strict');
const request = require('supertest');
const { createApp, CACHE_KEY } = require('../src/app');

const PRODUCTS = [
  { id: 1, name: 'Maize seed 10kg', price: '15000.00' },
  { id: 2, name: 'Fertiliser 50kg', price: '32000.00' },
];

function fakeCache(initial = {}) {
  const store = new Map(Object.entries(initial));
  return {
    store,
    calls: [],
    async get(key) {
      return store.get(key) ?? null;
    },
    async set(key, value, options) {
      this.calls.push({ op: 'set', key, options });
      store.set(key, value);
    },
    async del(key) {
      store.delete(key);
    },
    async ping() {
      return 'PONG';
    },
  };
}

function fakeDb(handler) {
  const calls = [];
  return {
    calls,
    async query(sql, params) {
      calls.push({ sql, params });
      return handler(sql, params);
    },
  };
}

const silent = { error() {} };
const build = (overrides = {}) =>
  createApp({
    db: fakeDb(() => ({ rows: PRODUCTS })),
    cache: fakeCache(),
    cacheTtlSeconds: 60,
    version: 'abc123',
    logger: silent,
    ...overrides,
  });

describe('GET /products', () => {
  test('reads from PostgreSQL on a cache miss and stores the result with a TTL', async () => {
    const cache = fakeCache();
    const res = await request(build({ cache })).get('/products');
    assert.equal(res.status, 200);
    assert.equal(res.body.source, 'database');
    assert.equal(res.body.version, 'abc123');
    assert.deepEqual(res.body.products, PRODUCTS);
    assert.deepEqual(cache.calls[0], { op: 'set', key: CACHE_KEY, options: { EX: 60 } });
  });

  test('serves from Redis on a cache hit without touching the database', async () => {
    const db = fakeDb(() => {
      throw new Error('should not be called');
    });
    const cache = fakeCache({ [CACHE_KEY]: JSON.stringify(PRODUCTS) });
    const res = await request(build({ db, cache })).get('/products');
    assert.equal(res.status, 200);
    assert.equal(res.body.source, 'cache');
    assert.equal(res.body.version, 'abc123');
    assert.equal(db.calls.length, 0);
  });

  test('returns 500 without leaking details when the database fails', async () => {
    const db = fakeDb(() => {
      throw new Error('connection refused at 10.0.0.5');
    });
    const res = await request(build({ db })).get('/products');
    assert.equal(res.status, 500);
    assert.deepEqual(res.body, { error: 'Internal server error' });
  });
});

describe('GET /products/:id', () => {
  test('returns a single product', async () => {
    const db = fakeDb((sql, [id]) => ({ rows: PRODUCTS.filter((p) => p.id === id) }));
    const res = await request(build({ db })).get('/products/2');
    assert.equal(res.status, 200);
    assert.equal(res.body.name, 'Fertiliser 50kg');
    assert.deepEqual(db.calls[0].params, [2]);
  });

  test('returns 404 for an unknown product', async () => {
    const res = await request(build({ db: fakeDb(() => ({ rows: [] })) })).get('/products/99');
    assert.equal(res.status, 404);
  });

  for (const bad of ['abc', '0', '-1', '1.5', 'healthz']) {
    test(`rejects invalid id "${bad}" before querying`, async () => {
      const db = fakeDb(() => ({ rows: [] }));
      const res = await request(build({ db })).get(`/products/${bad}`);
      assert.equal(res.status, 400);
      assert.equal(db.calls.length, 0);
    });
  }

  test('passes database errors to the error handler', async () => {
    const db = fakeDb(() => {
      throw new Error('boom');
    });
    const res = await request(build({ db })).get('/products/1');
    assert.equal(res.status, 500);
  });
});

describe('POST /products', () => {
  test('creates a product and invalidates the cached list', async () => {
    const cache = fakeCache({ [CACHE_KEY]: '[]' });
    const db = fakeDb((sql, params) => ({ rows: [{ id: 3, name: params[0], price: params[1] }] }));
    const res = await request(build({ db, cache }))
      .post('/products')
      .send({ name: '  Knapsack sprayer ', price: 25000 });
    assert.equal(res.status, 201);
    assert.equal(res.body.name, 'Knapsack sprayer');
    assert.equal(cache.store.has(CACHE_KEY), false);
  });

  for (const body of [{}, { name: 'x' }, { name: '', price: 5 }, { name: 'x', price: 0 }, { name: 7, price: 5 }]) {
    test(`rejects invalid body ${JSON.stringify(body)}`, async () => {
      const res = await request(build()).post('/products').send(body);
      assert.equal(res.status, 400);
    });
  }

  test('rejects malformed JSON with 400', async () => {
    const res = await request(build()).post('/products').set('Content-Type', 'application/json').send('{"name":');
    assert.equal(res.status, 400);
    assert.deepEqual(res.body, { error: 'Invalid request' });
  });

  test('returns 500 when the insert fails', async () => {
    const db = fakeDb(() => {
      throw new Error('unique violation');
    });
    const res = await request(build({ db })).post('/products').send({ name: 'x', price: 1 });
    assert.equal(res.status, 500);
  });
});

describe('operational behaviour', () => {
  test('healthz reports ok with the running version', async () => {
    const res = await request(build()).get('/healthz');
    assert.equal(res.status, 200);
    assert.deepEqual(res.body, { status: 'ok', version: 'abc123' });
  });

  test('healthz returns 503 without the error message when a dependency is down', async () => {
    const cache = fakeCache();
    cache.ping = async () => {
      throw new Error('ECONNREFUSED redis-svc:6379');
    };
    const res = await request(build({ cache })).get('/healthz');
    assert.equal(res.status, 503);
    assert.deepEqual(res.body, { status: 'unavailable' });
  });

  test('every response carries X-App-Version and no X-Powered-By', async () => {
    const res = await request(build()).get('/products');
    assert.equal(res.headers['x-app-version'], 'abc123');
    assert.equal(res.headers['x-powered-by'], undefined);
  });

  test('rate limits clients but never the health probe', async () => {
    const app = build({ rateLimitPerMinute: 2 });
    await request(app).get('/products').expect(200);
    await request(app).get('/products').expect(200);
    await request(app).get('/products').expect(429);
    await request(app).get('/healthz').expect(200);
  });
});

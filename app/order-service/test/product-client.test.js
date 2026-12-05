const { test } = require('node:test');
const assert = require('node:assert/strict');
const { createProductClient, UpstreamError } = require('../src/product-client');

const respond = (status, body = {}) => ({ status, ok: status >= 200 && status < 300, json: async () => body });

test('requests /products/<id> on the configured base URL', async () => {
  let called;
  const getProduct = createProductClient('http://product-service-svc:3000', {
    fetchImpl: async (url) => {
      called = url.toString();
      return respond(200, { id: 5 });
    },
  });
  assert.deepEqual(await getProduct(5), { id: 5 });
  assert.equal(called, 'http://product-service-svc:3000/products/5');
});

test('returns null when the product does not exist', async () => {
  const getProduct = createProductClient('http://p:3000', { fetchImpl: async () => respond(404) });
  assert.equal(await getProduct(1), null);
});

test('throws UpstreamError on a server error', async () => {
  const getProduct = createProductClient('http://p:3000', { fetchImpl: async () => respond(503) });
  await assert.rejects(getProduct(1), UpstreamError);
});

test('throws UpstreamError when the request fails or times out', async () => {
  const getProduct = createProductClient('http://p:3000', {
    fetchImpl: async () => {
      throw new Error('The operation was aborted due to timeout');
    },
  });
  await assert.rejects(getProduct(1), /unreachable/);
});

test('refuses anything but a positive integer id', async () => {
  const getProduct = createProductClient('http://p:3000', { fetchImpl: async () => respond(200) });
  for (const id of ['1', 0, -2, 1.5, '../admin']) {
    await assert.rejects(getProduct(id), TypeError);
  }
});

test('rejects an invalid base URL at start-up', () => {
  assert.throws(() => createProductClient('not a url'), TypeError);
});

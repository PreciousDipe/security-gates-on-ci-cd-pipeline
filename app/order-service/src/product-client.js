class UpstreamError extends Error {}

function createProductClient(baseUrl, { fetchImpl = fetch, timeoutMs = 3000 } = {}) {
  const base = new URL(baseUrl);

  return async function getProduct(productId) {
    if (!Number.isInteger(productId) || productId < 1) throw new TypeError('productId must be a positive integer');
    const url = new URL(`/products/${productId}`, base);
    let res;
    try {
      res = await fetchImpl(url, { signal: AbortSignal.timeout(timeoutMs) });
    } catch (err) {
      throw new UpstreamError(`product-service unreachable: ${err.message}`);
    }
    if (res.status === 404) return null;
    if (!res.ok) throw new UpstreamError(`product-service responded ${res.status}`);
    return res.json();
  };
}

module.exports = { createProductClient, UpstreamError };

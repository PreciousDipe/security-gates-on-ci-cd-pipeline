import http from 'k6/http';
import { check, group, sleep } from 'k6';

const BASE = __ENV.BASE_URL || 'https://staging.microservice-shop.preciousdipe.name.ng';

export const options = {
  scenarios: {
    browse_and_order: {
      executor: 'ramping-arrival-rate',
      startRate: 5,
      timeUnit: '1s',
      preAllocatedVUs: 20,
      maxVUs: 50,
      stages: [
        { target: 20, duration: '20s' },
        { target: 20, duration: '40s' },
        { target: 0, duration: '10s' },
      ],
    },
  },
  thresholds: {
    http_req_failed: ['rate<0.01'],
    http_req_duration: ['p(95)<500', 'p(99)<1000'],
    'http_req_duration{endpoint:products}': ['p(95)<400'],
    'http_req_duration{endpoint:create_order}': ['p(95)<800'],
    checks: ['rate>0.99'],
  },
  summaryTrendStats: ['avg', 'med', 'p(90)', 'p(95)', 'p(99)', 'max'],
};

export default function () {
  group('browse', () => {
    const res = http.get(`${BASE}/api/products`, { tags: { endpoint: 'products' } });
    check(res, {
      'products 200': (r) => r.status === 200,
      'products listed': (r) => (r.json('products') || []).length > 0,
    });
  });

  if (Math.random() < 0.2) {
    group('order', () => {
      const res = http.post(`${BASE}/api/orders`, JSON.stringify({ productId: 1, quantity: 1 }), {
        headers: { 'Content-Type': 'application/json' },
        tags: { endpoint: 'create_order' },
      });
      check(res, { 'order created': (r) => r.status === 201 });
    });
  }

  sleep(0.1);
}

export function handleSummary(data) {
  const m = data.metrics;
  const ms = (v) => `${Math.round(v)} ms`;
  const failed = Object.entries(data.metrics)
    .filter(([, metric]) => metric.thresholds && Object.values(metric.thresholds).some((t) => !t.ok))
    .map(([name]) => name);
  const md = [
    `### k6 load test: ${BASE}`,
    '',
    '| Metric | Value |',
    '|---|---|',
    `| Requests | ${m.http_reqs.values.count} (${m.http_reqs.values.rate.toFixed(1)}/s) |`,
    `| Error rate | ${(m.http_req_failed.values.rate * 100).toFixed(2)}% |`,
    `| Latency p50 / p95 / p99 | ${ms(m.http_req_duration.values.med)} / ${ms(m.http_req_duration.values['p(95)'])} / ${ms(m.http_req_duration.values['p(99)'])} |`,
    `| Checks passed | ${(m.checks.values.rate * 100).toFixed(2)}% |`,
    `| Thresholds | ${failed.length ? `:x: failed: ${failed.join(', ')}` : ':white_check_mark: all passed'} |`,
    '',
  ].join('\n');
  return { stdout: `${md}\n`, 'k6-summary.md': md, 'k6-summary.json': JSON.stringify(data, null, 2) };
}

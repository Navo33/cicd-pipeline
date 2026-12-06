// @vitest-environment node
import { describe, it, expect } from 'vitest';

const STAGING_URL = process.env.STAGING_URL?.replace(/\/+$/, '');

if (!STAGING_URL) {
  throw new Error(
    'STAGING_URL is not set. Run acceptance tests with STAGING_URL=http://<host>:<port> pnpm test:acceptance',
  );
}

const get = (path) => fetch(`${STAGING_URL}${path}`);

describe(`Acceptance: ${STAGING_URL}`, () => {
  it('serves the app shell at /', async () => {
    const res = await get('/');
    expect(res.status).toBe(200);
    expect(res.headers.get('content-type')).toContain('text/html');
    const html = await res.text();
    expect(html).toContain('<div id="root"></div>');
    expect(html).toContain('<title>CI/CD Demo</title>');
  });

  it('serves the JavaScript bundle referenced by the page', async () => {
    const html = await (await get('/')).text();
    const match = html.match(/<script[^>]+src="([^"]+\.js)"/);
    expect(match, 'no <script src=...js> found in index.html').not.toBeNull();
    const res = await get(match[1]);
    expect(res.status).toBe(200);
    expect(res.headers.get('content-type')).toMatch(/javascript/);
  });

  it('falls back to the app shell for client-side routes', async () => {
    const res = await get('/some/client/route');
    expect(res.status).toBe(200);
    expect(await res.text()).toContain('<div id="root"></div>');
  });

  it('reports health with a version', async () => {
    const res = await get('/health');
    expect(res.status).toBe(200);
    const body = await res.json();
    expect(body.status).toBe('ok');
    expect(typeof body.version).toBe('string');
  });
});

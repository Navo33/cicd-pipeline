import { describe, it, expect, beforeAll } from 'vitest';

const STAGING_URL = process.env.STAGING_URL?.replace(/\/+$/, '');

if (!STAGING_URL) {
  throw new Error(
    'STAGING_URL is not set. Run acceptance tests with STAGING_URL=http://<host>:<port> pnpm test:acceptance',
  );
}

async function api(path, options = {}) {
  const res = await fetch(`${STAGING_URL}${path}`, {
    ...options,
    headers: { 'content-type': 'application/json', ...options.headers },
  });
  const text = await res.text();
  return { status: res.status, body: text ? JSON.parse(text) : undefined };
}

describe(`Acceptance: ${STAGING_URL}`, () => {
  beforeAll(async () => {
    const { status, body } = await api('/health');
    expect(status).toBe(200);
    expect(body.status).toBe('ok');
  });

  it('user can create an item, see it in the list, and fetch it by id', async () => {
    const name = `acceptance-${Date.now()}`;

    const created = await api('/api/items', {
      method: 'POST',
      body: JSON.stringify({ name }),
    });
    expect(created.status).toBe(201);
    expect(created.body.name).toBe(name);

    const list = await api('/api/items');
    expect(list.status).toBe(200);
    expect(list.body.map((i) => i.id)).toContain(created.body.id);

    const fetched = await api(`/api/items/${created.body.id}`);
    expect(fetched.status).toBe(200);
    expect(fetched.body).toEqual(created.body);
  });

  it('invalid input is rejected with 400', async () => {
    const res = await api('/api/items', {
      method: 'POST',
      body: JSON.stringify({ name: '' }),
    });
    expect(res.status).toBe(400);
  });
});

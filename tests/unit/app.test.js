import { describe, it, expect, beforeEach } from 'vitest';
import request from 'supertest';
import { createApp } from '../../src/app.js';

describe('API', () => {
  let app;

  beforeEach(() => {
    app = createApp();
  });

  it('GET /health returns ok with a version', async () => {
    const res = await request(app).get('/health');
    expect(res.status).toBe(200);
    expect(res.body.status).toBe('ok');
    expect(typeof res.body.version).toBe('string');
  });

  it('GET /api/items starts empty', async () => {
    const res = await request(app).get('/api/items');
    expect(res.status).toBe(200);
    expect(res.body).toEqual([]);
  });

  it('POST /api/items creates an item', async () => {
    const res = await request(app).post('/api/items').send({ name: 'Widget' });
    expect(res.status).toBe(201);
    expect(res.body).toMatchObject({ name: 'Widget' });
    expect(res.body.id).toBeDefined();
  });

  it('POST /api/items rejects missing name', async () => {
    const res = await request(app).post('/api/items').send({});
    expect(res.status).toBe(400);
  });

  it('POST /api/items rejects empty name', async () => {
    const res = await request(app).post('/api/items').send({ name: '   ' });
    expect(res.status).toBe(400);
  });

  it('GET /api/items/:id returns the created item', async () => {
    const created = await request(app).post('/api/items').send({ name: 'Gadget' });
    const res = await request(app).get(`/api/items/${created.body.id}`);
    expect(res.status).toBe(200);
    expect(res.body).toEqual(created.body);
  });

  it('GET /api/items/:id returns 404 for unknown id', async () => {
    const res = await request(app).get('/api/items/does-not-exist');
    expect(res.status).toBe(404);
  });
});

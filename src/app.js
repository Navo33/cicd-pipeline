import express from 'express';

export function createApp() {
  const app = express();
  app.use(express.json());

  const items = new Map();
  let nextId = 1;

  app.get('/health', (req, res) => {
    res.json({ status: 'ok', version: process.env.APP_VERSION || 'dev' });
  });

  app.get('/api/items', (req, res) => {
    res.json([...items.values()]);
  });

  app.get('/api/items/:id', (req, res) => {
    const item = items.get(req.params.id);
    if (!item) return res.status(404).json({ error: 'Item not found' });
    res.json(item);
  });

  app.post('/api/items', (req, res) => {
    const name = req.body?.name;
    if (typeof name !== 'string' || name.trim() === '') {
      return res.status(400).json({ error: 'name is required' });
    }
    const item = { id: String(nextId++), name: name.trim() };
    items.set(item.id, item);
    res.status(201).json(item);
  });

  return app;
}

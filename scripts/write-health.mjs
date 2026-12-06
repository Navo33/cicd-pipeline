import { mkdirSync, writeFileSync } from 'node:fs';

const version = process.env.APP_VERSION || 'dev';
mkdirSync('dist', { recursive: true });
writeFileSync('dist/health.json', JSON.stringify({ status: 'ok', version }));
console.log(`Wrote dist/health.json (version ${version})`);

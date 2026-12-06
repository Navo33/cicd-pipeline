import { afterEach, describe, it, expect, vi } from 'vitest';
import { cleanup, render, screen } from '@testing-library/react';
import App from '../../src/App.jsx';

afterEach(() => {
  cleanup();
  vi.unstubAllGlobals();
});

describe('App', () => {
  it('renders the heading', () => {
    vi.stubGlobal('fetch', vi.fn(() => new Promise(() => {})));
    render(<App />);
    expect(screen.getByRole('heading', { name: 'CI/CD Demo' })).toBeTruthy();
  });

  it('shows the deployed version reported by /health', async () => {
    vi.stubGlobal(
      'fetch',
      vi.fn(() => Promise.resolve({ ok: true, json: () => Promise.resolve({ status: 'ok', version: 'abc123' }) })),
    );
    render(<App />);
    expect((await screen.findByTestId('version')).textContent).toBe('Deployed version: abc123');
  });

  it('shows unknown when /health fails', async () => {
    vi.stubGlobal('fetch', vi.fn(() => Promise.reject(new Error('offline'))));
    render(<App />);
    expect((await screen.findByText('Deployed version: unknown')).textContent).toContain('unknown');
  });
});

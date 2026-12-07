import { useEffect, useState } from 'react';

export default function App() {
  const [health, setHealth] = useState({ state: 'loading' });

  useEffect(() => {
    let cancelled = false;
    fetch('/health')
      .then((res) => {
        if (!res.ok) throw new Error(`HTTP ${res.status}`);
        return res.json();
      })
      .then((data) => {
        if (!cancelled) setHealth({ state: 'ok', version: data.version });
      })
      .catch(() => {
        if (!cancelled) setHealth({ state: 'error' });
      });
    return () => {
      cancelled = true;
    };
  }, []);

  return (
    <main className="page">
      <h1>CI/CD Demo</h1>
      <p>Placeholder frontend deployed through the GitHub Actions pipeline.</p>
      <p data-testid="version">
        {health.state === 'loading' && 'Checking deployed version…'}
        {health.state === 'ok' && `Deployed version: ${health.version}`}
        {health.state === 'error' && 'Deployed version: unknown'}
      </p>
    </main>
  );
}

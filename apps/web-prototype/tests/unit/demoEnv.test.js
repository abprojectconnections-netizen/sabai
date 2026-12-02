import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { describe, expect, it } from 'vitest';
import { parseConfig } from '../../src/config/env.js';

// The public Firebase demo must stay on mock data: never a real API, never "production", analytics off.
function readEnvFile(name) {
  const text = readFileSync(resolve(process.cwd(), name), 'utf8'); // vitest runs from the package root
  return Object.fromEntries(
    text.split('\n').filter((l) => l.trim() && !l.startsWith('#')).map((l) => {
      const i = l.indexOf('=');
      return [l.slice(0, i).trim(), l.slice(i + 1).trim()];
    }),
  );
}

describe('.env.demo (Firebase Hosting demo)', () => {
  it('is a BETA build on the mock repository, with analytics off', () => {
    const env = readEnvFile('.env.demo');
    expect(Object.keys(env).filter((k) => k.includes('URL') || k.includes('FIREBASE'))).toEqual([]);
    const cfg = parseConfig({ ...env, MODE: 'demo' });
    expect(cfg.appEnv).toBe('beta');
    expect(cfg.apiMode).toBe('mock');
    expect(cfg.apiBaseUrl).toBe('');
    expect(cfg.isProduction).toBe(false);
    expect(cfg.firebase).toBeNull();
  });
});

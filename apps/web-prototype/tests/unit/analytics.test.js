import { describe, expect, it, vi } from 'vitest';
import { CONSENT_KEY, createAnalytics, readConsent, sanitizeEvent } from '../../src/platform/analytics';

const firebase = { apiKey: 'k', projectId: 'p', appId: '1:1:web:a', measurementId: 'G-T' };
const memory = (init = {}) => {
  const m = new Map(Object.entries(init));
  return { getItem: (k) => (m.has(k) ? m.get(k) : null), setItem: (k, v) => m.set(k, String(v)), m };
};
function fakeSdk({ supported = true } = {}) {
  const calls = { init: 0, log: [], enabled: [] };
  const loader = vi.fn(async () => [
    { initializeApp: () => { calls.init += 1; return {}; }, getApps: () => [] },
    { getAnalytics: () => ({}), isSupported: async () => supported, logEvent: (_a, n, p) => calls.log.push([n, p]), setAnalyticsCollectionEnabled: (_a, on) => calls.enabled.push(on) },
  ]);
  return { loader, calls };
}

describe('analytics consent and privacy', () => {
  it('asks first: nothing is loaded or sent before consent, and a refusal never loads the SDK', async () => {
    const { loader, calls } = fakeSdk();
    const storage = memory();
    const a = createAnalytics({ firebase, storage, loader });
    expect(a.available).toBe(true);
    expect(a.consent()).toBeNull();
    await a.track('screen_view', { screen_name: 'home' });
    await a.setConsent(false);
    await a.track('screen_view', { screen_name: 'home' });
    expect(loader).not.toHaveBeenCalled();
    expect(calls.log).toEqual([]);
    expect(storage.m.get(CONSENT_KEY)).toBe('denied');
  });
  it('after consent it loads once and sends only allow-listed, non-personal parameters', async () => {
    const { loader, calls } = fakeSdk();
    const a = createAnalytics({ firebase, storage: memory(), loader });
    await a.setConsent(true);
    await a.track('screen_view', { screen_name: 'listing', email: 'a@b.co', user_id: 'u1' });
    await a.track('booking_completed', { item_category: 'hotel', quantity: 2, booking_code: 'SB1', amount: 2980 });
    await a.track('login', { method: 'password' }); // not an allowed event
    expect(loader).toHaveBeenCalledTimes(1);
    expect(calls.init).toBe(1);
    expect(calls.log).toEqual([['screen_view', { screen_name: 'listing' }], ['booking_completed', { item_category: 'hotel', quantity: 2 }]]);
  });
  it('withdrawing disables collection at once and later events are dropped; the choice is remembered', async () => {
    const { loader, calls } = fakeSdk();
    const storage = memory({ [CONSENT_KEY]: 'granted' });
    const a = createAnalytics({ firebase, storage, loader });
    expect(a.consent()).toBe('granted');
    await a.track('screen_view', { screen_name: 'home' });
    await a.setConsent(false);
    await a.track('screen_view', { screen_name: 'profile' });
    expect(calls.enabled).toEqual([false]);
    expect(calls.log).toEqual([['screen_view', { screen_name: 'home' }]]);
    expect(readConsent(storage)).toBe('denied');
  });
  it('never breaks the app: unsupported browser, failing loader, broken storage, no config', async () => {
    const unsupported = fakeSdk({ supported: false });
    const a = createAnalytics({ firebase, storage: memory(), loader: unsupported.loader });
    await a.setConsent(true);
    await a.track('screen_view', { screen_name: 'home' });
    expect(unsupported.calls.init).toBe(0);

    const b = createAnalytics({ firebase, storage: memory(), loader: async () => { throw new Error('offline'); } });
    await expect(b.setConsent(true)).resolves.toBeUndefined();
    await expect(b.track('screen_view', { screen_name: 'home' })).resolves.toBeUndefined();

    const broken = { getItem: () => { throw new Error('denied'); }, setItem: () => { throw new Error('denied'); } };
    expect(readConsent(broken)).toBeNull();
    await expect(createAnalytics({ firebase, storage: broken, loader: fakeSdk().loader }).setConsent(true)).resolves.toBeUndefined();

    const off = fakeSdk();
    const c = createAnalytics({ firebase: null, storage: memory(), loader: off.loader });
    expect(c.available).toBe(false);
    await c.setConsent(true);
    await c.track('screen_view', { screen_name: 'home' });
    expect(off.loader).not.toHaveBeenCalled();
  });
  it('sanitizes values: short strings and finite numbers only', () => {
    expect(sanitizeEvent('screen_view', { screen_name: 'x'.repeat(41) })).toEqual({});
    expect(sanitizeEvent('booking_completed', { item_category: 'tour', quantity: Infinity })).toEqual({ item_category: 'tour' });
    expect(sanitizeEvent('nope', {})).toBeNull();
  });
});

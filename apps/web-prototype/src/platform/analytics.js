/**
 * Firebase Analytics behind explicit consent (Thailand PDPA: analytics cookies need opt-in, and withdrawing must be as easy).
 *
 * Rules:
 *  - Nothing is loaded, initialised or sent unless Firebase is configured AND the user granted consent. Default: off.
 *  - The Firebase SDK is downloaded only after consent (dynamic import), so users who decline never fetch it.
 *  - Withdrawing consent disables collection immediately; events after that are dropped.
 *  - Events carry no personal data: only allow-listed parameter names with short primitive values
 *    (no user ids, e-mails, names, booking codes or payment references).
 */

export const CONSENT_KEY = 'sabai.analyticsConsent.v1';

/** Event names the app may send, and the parameters each may carry. */
export const ALLOWED_EVENTS = {
  screen_view: ['screen_name'],
  booking_completed: ['item_category', 'quantity'],
};

export function readConsent(storage) {
  try {
    const v = storage?.getItem(CONSENT_KEY);
    return v === 'granted' || v === 'denied' ? v : null;
  } catch {
    return null;
  }
}

function writeConsent(storage, value) {
  try {
    storage?.setItem(CONSENT_KEY, value);
  } catch {
    // storage unavailable (private mode): consent then lasts for this visit only
  }
}

/** Keeps only allow-listed params with short strings or finite numbers. Returns null for an unknown event. */
export function sanitizeEvent(name, params = {}) {
  const allowed = ALLOWED_EVENTS[name];
  if (!allowed) return null;
  const out = {};
  for (const k of allowed) {
    const v = params[k];
    if (typeof v === 'number' && Number.isFinite(v)) out[k] = v;
    else if (typeof v === 'string' && v.length > 0 && v.length <= 40) out[k] = v;
  }
  return out;
}

// Modular packages only (@firebase/app + @firebase/analytics): the umbrella `firebase` package also installs Firestore and
// gRPC, which this app does not use and which carried known vulnerabilities.
const defaultLoader = () => Promise.all([import('@firebase/app'), import('@firebase/analytics')]);

/**
 * @param {{ firebase: object | null, storage?: Storage, loader?: () => Promise<[any, any]> }} opts
 * `loader` is injectable so tests never touch the network or the real SDK.
 */
export function createAnalytics({ firebase, storage, loader = defaultLoader }) {
  let consent = firebase ? readConsent(storage) : 'denied';
  let started = null; // Promise<{ log, setEnabled } | null>

  const start = () => {
    if (!started) {
      started = (async () => {
        try {
          const [{ initializeApp, getApps }, { getAnalytics, isSupported, logEvent, setAnalyticsCollectionEnabled }] = await loader();
          if (!(await isSupported())) return null; // e.g. cookies or IndexedDB blocked
          const app = getApps().length ? getApps()[0] : initializeApp(firebase);
          const a = getAnalytics(app);
          return { log: (n, p) => logEvent(a, n, p), setEnabled: (on) => setAnalyticsCollectionEnabled(a, on) };
        } catch {
          return null; // analytics must never break the app
        }
      })();
    }
    return started;
  };

  if (consent === 'granted') start();

  return {
    /** Firebase is configured, so the consent question applies. */
    available: Boolean(firebase),
    /** 'granted' | 'denied' | null (not asked yet). */
    consent: () => consent,
    async setConsent(granted) {
      if (!firebase) return;
      consent = granted ? 'granted' : 'denied';
      writeConsent(storage, consent);
      if (granted) {
        const s = await start();
        s?.setEnabled(true);
      } else if (started) {
        const s = await started;
        s?.setEnabled(false);
      }
    },
    /** Sends an allow-listed event when consent is granted; otherwise does nothing. */
    async track(name, params) {
      if (consent !== 'granted') return;
      const clean = sanitizeEvent(name, params);
      if (!clean) return;
      const s = await start();
      if (consent === 'granted') s?.log(name, clean);
    },
  };
}

import { sha256HexString } from './sha256';

const TRACK_ENDPOINT =
  (import.meta.env.VITE_TRACK_ENDPOINT as string | undefined) ||
  (typeof window !== 'undefined' && window.location.hostname === 'clouddrive.naborajs.me'
    ? 'https://api.naborajs.me/functions/v1/clouddrive-web-track'
    : '');

const VISITOR_KEY = 'nscd_web_vid_v1';
const SESSION_KEY = 'nscd_web_sid_v1';
const OPT_OUT_KEY = 'nscd_no_telemetry';

export type AnalyticsCategory =
  | 'navigation'
  | 'demo'
  | 'download'
  | 'media'
  | 'engagement'
  | 'theme'
  | 'security'
  | 'system';

interface DeviceMeta {
  os_family: string;
  os_version: string;
  browser_family: string;
  browser_version: string;
  device_type: 'desktop' | 'mobile' | 'tablet';
  screen_bucket: string;
  viewport_bucket: string;
  language: string;
  timezone: string;
  connection_type: string;
  reduced_motion: boolean;
}

function getOrCreateHashId(storage: Storage, key: string): Promise<string> {
  let raw = '';
  try {
    raw = storage.getItem(key) || '';
    if (!raw) {
      raw = crypto.randomUUID();
      storage.setItem(key, raw);
    }
  } catch {
    raw = `${Date.now()}-${Math.random()}`;
  }
  return sha256HexString(`nscd-web:${key}:${raw}`);
}

function detectDevice(): DeviceMeta {
  const ua = navigator.userAgent || '';
  let os_family = 'unknown';
  let os_version = '';
  if (/Windows NT 10\.0/i.test(ua)) {
    os_family = 'windows';
    os_version = '10/11';
  } else if (/Windows/i.test(ua)) {
    os_family = 'windows';
  } else {
    const androidMatch = ua.match(/Android\s+([\d.]+)/i);
    if (androidMatch) {
      os_family = 'android';
      os_version = androidMatch[1];
    } else if (/iPhone|iPad|iPod/i.test(ua)) {
      os_family = 'ios';
    } else if (/Mac OS X/i.test(ua)) {
      os_family = 'macos';
    } else if (/Linux/i.test(ua)) {
      os_family = 'linux';
    }
  }

  let browser_family = 'unknown';
  let browser_version = '';
  const edgeM = ua.match(/Edg\/([\d.]+)/i);
  const chromeM = ua.match(/Chrome\/([\d.]+)/i);
  const ffM = ua.match(/Firefox\/([\d.]+)/i);
  const safariM = ua.match(/Version\/([\d.]+).*Safari/i);
  if (edgeM) {
    browser_family = 'edge';
    browser_version = edgeM[1].split('.')[0];
  } else if (chromeM) {
    browser_family = 'chrome';
    browser_version = chromeM[1].split('.')[0];
  } else if (ffM) {
    browser_family = 'firefox';
    browser_version = ffM[1].split('.')[0];
  } else if (safariM) {
    browser_family = 'safari';
    browser_version = safariM[1].split('.')[0];
  }

  const w = window.innerWidth || 1280;
  const device_type: DeviceMeta['device_type'] =
    /Tablet|iPad/i.test(ua) ? 'tablet' : /Mobi|Android/i.test(ua) || w < 640 ? 'mobile' : 'desktop';

  const sw = window.screen?.width ?? 0;
  const sh = window.screen?.height ?? 0;
  const vh = window.innerHeight ?? 0;

  const navConn = (navigator as Navigator & { connection?: { effectiveType?: string } }).connection;
  const reduced_motion = window.matchMedia?.('(prefers-reduced-motion: reduce)').matches ?? false;

  return {
    os_family,
    os_version,
    browser_family,
    browser_version,
    device_type,
    screen_bucket: `${Math.round(sw / 100) * 100}x${Math.round(sh / 100) * 100}`,
    viewport_bucket: `${Math.round(w / 100) * 100}x${Math.round(vh / 100) * 100}`,
    language: navigator.language || 'en',
    timezone: Intl.DateTimeFormat().resolvedOptions().timeZone || 'UTC',
    connection_type: navConn?.effectiveType || 'unknown',
    reduced_motion,
  };
}

function getAttribution() {
  const params = new URLSearchParams(window.location.search);
  let referrer_host = '';
  let referrer_path = '';
  try {
    if (document.referrer) {
      const u = new URL(document.referrer);
      if (u.host !== window.location.host) {
        referrer_host = u.host;
        referrer_path = u.pathname;
      }
    }
  } catch {
    // ignore malformed referrer
  }
  return {
    referrer_host: referrer_host || null,
    referrer_path: referrer_path || null,
    utm_source: params.get('utm_source'),
    utm_medium: params.get('utm_medium'),
    utm_campaign: params.get('utm_campaign'),
    utm_term: params.get('utm_term'),
    utm_content: params.get('utm_content'),
  };
}

class WebAnalyticsClient {
  private startedAt = Date.now();
  private maxScroll = 0;
  private visitorHash: string | null = null;
  private sessionHash: string | null = null;
  private idPromise: Promise<void> | null = null;
  private gpuTier = 'balanced';
  private activeTheme = 'GraphiteMonoDark';
  private endpointMissing = false;
  private initialized = false;

  isDisabled(): boolean {
    if (typeof window === 'undefined' || !TRACK_ENDPOINT) return true;
    try {
      const nav = navigator as Navigator & { globalPrivacyControl?: boolean };
      if (navigator.doNotTrack === '1' || nav.globalPrivacyControl === true) return true;
      if (localStorage.getItem(OPT_OUT_KEY) === '1') return true;
    } catch {
      return false;
    }
    return false;
  }

  setContext(theme: string, gpuTier?: string) {
    this.activeTheme = theme;
    if (gpuTier) this.gpuTier = gpuTier;
  }

  updateScroll(pct: number) {
    const rounded = Math.max(0, Math.min(100, Math.round(pct)));
    if (rounded > this.maxScroll) this.maxScroll = rounded;
  }

  private ensureIds(): Promise<void> {
    if (this.visitorHash && this.sessionHash) return Promise.resolve();
    if (!this.idPromise) {
      this.idPromise = (async () => {
        if (!this.visitorHash) this.visitorHash = await getOrCreateHashId(localStorage, VISITOR_KEY);
        if (!this.sessionHash) this.sessionHash = await getOrCreateHashId(sessionStorage, SESSION_KEY);
      })();
    }
    return this.idPromise;
  }

  private sendKeepalive(event_name: string, category: AnalyticsCategory, target?: string) {
    if (this.isDisabled() || this.endpointMissing || !this.visitorHash || !this.sessionHash) return;
    try {
      void fetch(TRACK_ENDPOINT, {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify(this.buildPayload(event_name, category, target)),
        keepalive: true,
        credentials: 'omit',
      }).catch(() => undefined);
    } catch {
      // silent
    }
  }

  init() {
    if (this.initialized || this.isDisabled()) return;
    this.initialized = true;
    void this.track('page_view', 'navigation', window.location.pathname || '/');

    document.addEventListener('visibilitychange', () => {
      if (document.visibilityState === 'hidden') {
        this.sendKeepalive('heartbeat', 'system', 'hidden');
      }
    });
    window.addEventListener('pagehide', () => {
      this.sendKeepalive('heartbeat', 'system', 'pagehide');
    });
  }

  private buildPayload(
    event_name: string,
    category: AnalyticsCategory,
    target?: string,
    props?: Record<string, unknown>
  ) {
    const dev = detectDevice();
    const attr = getAttribution();
    return {
      visitor_hash: this.visitorHash,
      session_hash: this.sessionHash,
      event_name,
      category,
      target: target ?? null,
      path: window.location.pathname || '/',
      props: props ?? {},
      theme: this.activeTheme,
      gpu_tier: this.gpuTier,
      scroll_pct: this.maxScroll,
      duration_sec: Math.round((Date.now() - this.startedAt) / 1000),
      ...dev,
      ...attr,
    };
  }

  async track(
    event_name: string,
    category: AnalyticsCategory,
    target?: string,
    props?: Record<string, unknown>
  ) {
    if (this.isDisabled() || this.endpointMissing) return;
    try {
      await this.ensureIds();
      const res = await fetch(TRACK_ENDPOINT, {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify(this.buildPayload(event_name, category, target, props)),
        keepalive: true,
        credentials: 'omit',
      });
      // Permanently mute only if edge function isn't deployed yet (404)
      if (res.status === 404) {
        this.endpointMissing = true;
      }
    } catch {
      // Transient network error — do not permanently disable analytics
    }
  }
}

export const analytics = new WebAnalyticsClient();

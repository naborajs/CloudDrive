-- NS Cloud Drive Website Analytics & Future Admin Portal Foundation
-- Isolated schema: clouddrive (RLS enabled, service_role only — zero anon/authenticated reads)
-- Date: 2027-01-01
-- Privacy guarantees:
--   - Raw client IPs are NEVER persisted (only day-rotated salted SHA-256 rate-limit buckets + Cloudflare edge geo headers).
--   - Visitor & session IDs are 64-char SHA-256 hashes of client-generated UUIDs.
--   - Zero uploaded file contents, zero cloud tokens, zero passwords, zero arbitrary local filenames stored.
--   - Honors Do-Not-Track & Global Privacy Control on client and edge.
--   - Ready for future single-supervisor Admin Portal (overview RPC + CMS content table + retention pruner).

BEGIN;

-- 1. Unique Website Visitors
CREATE TABLE IF NOT EXISTS clouddrive.web_visitors (
  visitor_hash TEXT PRIMARY KEY CHECK (visitor_hash ~ '^[a-f0-9]{64}$'),
  first_seen_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  last_seen_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  visit_count INTEGER NOT NULL DEFAULT 1 CHECK (visit_count >= 1),
  active_days INTEGER NOT NULL DEFAULT 1 CHECK (active_days >= 1),
  last_active_day DATE NOT NULL DEFAULT ((now() AT TIME ZONE 'UTC')::date),
  first_referrer_host TEXT,
  first_utm_source TEXT,
  first_utm_medium TEXT,
  first_utm_campaign TEXT,
  first_utm_term TEXT,
  first_utm_content TEXT,
  os_family TEXT NOT NULL DEFAULT 'unknown',
  os_version TEXT,
  browser_family TEXT NOT NULL DEFAULT 'unknown',
  browser_version TEXT,
  device_type TEXT NOT NULL DEFAULT 'desktop' CHECK (device_type = ANY (ARRAY['desktop', 'mobile', 'tablet', 'bot', 'unknown'])),
  gpu_tier TEXT NOT NULL DEFAULT 'unknown' CHECK (gpu_tier = ANY (ARRAY['high', 'balanced', 'low', 'none', 'unknown'])),
  screen_bucket TEXT,
  viewport_bucket TEXT,
  language TEXT,
  timezone TEXT,
  country_code TEXT,
  region TEXT,
  preferred_theme TEXT,
  reduced_motion BOOLEAN NOT NULL DEFAULT false,
  has_downloaded BOOLEAN NOT NULL DEFAULT false,
  has_used_demo BOOLEAN NOT NULL DEFAULT false,
  has_verified_sha256 BOOLEAN NOT NULL DEFAULT false,
  total_events INTEGER NOT NULL DEFAULT 0 CHECK (total_events >= 0),
  total_downloads INTEGER NOT NULL DEFAULT 0 CHECK (total_downloads >= 0),
  total_duration_sec INTEGER NOT NULL DEFAULT 0 CHECK (total_duration_sec >= 0),
  is_bot BOOLEAN NOT NULL DEFAULT false,
  is_excluded BOOLEAN NOT NULL DEFAULT false,
  exclude_reason TEXT
);

CREATE INDEX IF NOT EXISTS idx_web_visitors_last_seen
  ON clouddrive.web_visitors (last_seen_at DESC)
  WHERE is_bot = false AND is_excluded = false;

CREATE INDEX IF NOT EXISTS idx_web_visitors_country
  ON clouddrive.web_visitors (country_code)
  WHERE is_bot = false AND is_excluded = false;

ALTER TABLE clouddrive.web_visitors ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE clouddrive.web_visitors FROM PUBLIC, anon, authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON TABLE clouddrive.web_visitors TO service_role;

-- 2. Website Sessions
CREATE TABLE IF NOT EXISTS clouddrive.web_sessions (
  session_hash TEXT PRIMARY KEY CHECK (session_hash ~ '^[a-f0-9]{64}$'),
  visitor_hash TEXT NOT NULL REFERENCES clouddrive.web_visitors(visitor_hash) ON DELETE CASCADE,
  started_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  last_event_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  ended_at TIMESTAMPTZ,
  duration_sec INTEGER NOT NULL DEFAULT 0 CHECK (duration_sec >= 0),
  page_views INTEGER NOT NULL DEFAULT 0 CHECK (page_views >= 0),
  max_scroll_pct SMALLINT NOT NULL DEFAULT 0 CHECK (max_scroll_pct BETWEEN 0 AND 100),
  landing_path TEXT NOT NULL DEFAULT '/',
  referrer_host TEXT,
  referrer_path TEXT,
  utm_source TEXT,
  utm_medium TEXT,
  utm_campaign TEXT,
  utm_term TEXT,
  utm_content TEXT,
  os_family TEXT NOT NULL DEFAULT 'unknown',
  browser_family TEXT NOT NULL DEFAULT 'unknown',
  device_type TEXT NOT NULL DEFAULT 'desktop',
  country_code TEXT,
  region TEXT,
  initial_theme TEXT,
  final_theme TEXT,
  connection_type TEXT,
  is_returning BOOLEAN NOT NULL DEFAULT false,
  is_bot BOOLEAN NOT NULL DEFAULT false
);

CREATE INDEX IF NOT EXISTS idx_web_sessions_visitor
  ON clouddrive.web_sessions (visitor_hash, started_at DESC);

CREATE INDEX IF NOT EXISTS idx_web_sessions_started
  ON clouddrive.web_sessions (started_at DESC)
  WHERE is_bot = false;

ALTER TABLE clouddrive.web_sessions ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE clouddrive.web_sessions FROM PUBLIC, anon, authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON TABLE clouddrive.web_sessions TO service_role;

-- 3. Granular Website Events
CREATE TABLE IF NOT EXISTS clouddrive.web_events (
  id BIGSERIAL PRIMARY KEY,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  session_hash TEXT NOT NULL REFERENCES clouddrive.web_sessions(session_hash) ON DELETE CASCADE,
  visitor_hash TEXT NOT NULL REFERENCES clouddrive.web_visitors(visitor_hash) ON DELETE CASCADE,
  event_name TEXT NOT NULL CHECK (event_name ~ '^[a-z0-9_]{2,48}$'),
  category TEXT NOT NULL CHECK (category = ANY (ARRAY['navigation', 'demo', 'download', 'media', 'engagement', 'theme', 'security', 'system'])),
  target TEXT,
  path TEXT NOT NULL DEFAULT '/',
  props JSONB NOT NULL DEFAULT '{}'::jsonb
);

CREATE INDEX IF NOT EXISTS idx_web_events_created
  ON clouddrive.web_events (created_at DESC);

CREATE INDEX IF NOT EXISTS idx_web_events_name_time
  ON clouddrive.web_events (event_name, created_at DESC);

CREATE INDEX IF NOT EXISTS idx_web_events_session
  ON clouddrive.web_events (session_hash, created_at ASC);

ALTER TABLE clouddrive.web_events ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE clouddrive.web_events FROM PUBLIC, anon, authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON TABLE clouddrive.web_events TO service_role;
GRANT USAGE, SELECT ON SEQUENCE clouddrive.web_events_id_seq TO service_role;

-- 4. Download Intent & SHA-256 Verification Log
CREATE TABLE IF NOT EXISTS clouddrive.web_downloads (
  id BIGSERIAL PRIMARY KEY,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  session_hash TEXT NOT NULL REFERENCES clouddrive.web_sessions(session_hash) ON DELETE CASCADE,
  visitor_hash TEXT NOT NULL REFERENCES clouddrive.web_visitors(visitor_hash) ON DELETE CASCADE,
  release_tag TEXT NOT NULL,
  asset_name TEXT NOT NULL,
  asset_kind TEXT NOT NULL CHECK (asset_kind = ANY (ARRAY['win_zip', 'win_exe', 'linux_tar', 'android_apk', 'checksum', 'other'])),
  source_section TEXT NOT NULL DEFAULT 'downloads_hub',
  visitor_os TEXT,
  device_type TEXT,
  country_code TEXT,
  referrer_host TEXT,
  utm_source TEXT,
  utm_campaign TEXT,
  verified_sha256 BOOLEAN NOT NULL DEFAULT false
);

CREATE INDEX IF NOT EXISTS idx_web_downloads_time
  ON clouddrive.web_downloads (created_at DESC);

CREATE INDEX IF NOT EXISTS idx_web_downloads_asset_kind
  ON clouddrive.web_downloads (asset_kind, created_at DESC);

ALTER TABLE clouddrive.web_downloads ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE clouddrive.web_downloads FROM PUBLIC, anon, authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON TABLE clouddrive.web_downloads TO service_role;
GRANT USAGE, SELECT ON SEQUENCE clouddrive.web_downloads_id_seq TO service_role;

-- 5. Daily Rollups for Fast Future Admin Portal Charts
CREATE TABLE IF NOT EXISTS clouddrive.web_daily_rollups (
  day_utc DATE PRIMARY KEY,
  unique_visitors INTEGER NOT NULL DEFAULT 0,
  returning_visitors INTEGER NOT NULL DEFAULT 0,
  sessions_count INTEGER NOT NULL DEFAULT 0,
  page_views INTEGER NOT NULL DEFAULT 0,
  demo_users INTEGER NOT NULL DEFAULT 0,
  download_clicks INTEGER NOT NULL DEFAULT 0,
  sha256_verifications INTEGER NOT NULL DEFAULT 0,
  video_plays INTEGER NOT NULL DEFAULT 0,
  avg_duration_sec INTEGER NOT NULL DEFAULT 0,
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

ALTER TABLE clouddrive.web_daily_rollups ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE clouddrive.web_daily_rollups FROM PUBLIC, anon, authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON TABLE clouddrive.web_daily_rollups TO service_role;

-- 6. Future Single-Supervisor Admin CMS Content Table (announcements, uploads, videos, spotlights)
CREATE TABLE IF NOT EXISTS clouddrive.admin_content (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  slug TEXT NOT NULL UNIQUE,
  kind TEXT NOT NULL CHECK (kind = ANY (ARRAY['announcement', 'video', 'screenshot', 'changelog', 'asset', 'banner'])),
  title TEXT NOT NULL,
  body TEXT,
  media_url TEXT CHECK (media_url IS NULL OR media_url ~ '^(https?://|/)'),
  metadata JSONB NOT NULL DEFAULT '{}'::jsonb,
  is_published BOOLEAN NOT NULL DEFAULT false,
  sort_order INTEGER NOT NULL DEFAULT 0,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

ALTER TABLE clouddrive.admin_content ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE clouddrive.admin_content FROM PUBLIC, anon, authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON TABLE clouddrive.admin_content TO service_role;

-- 7. Safe JSON cast helpers (prevent 22P02/22003 crashes before rate limiting)
CREATE OR REPLACE FUNCTION clouddrive._safe_json_int(p_val JSONB, p_default INTEGER DEFAULT 0)
RETURNS INTEGER
LANGUAGE plpgsql
IMMUTABLE
SET search_path TO 'clouddrive', 'pg_temp'
AS $function$
DECLARE
  v_txt TEXT;
BEGIN
  IF p_val IS NULL OR jsonb_typeof(p_val) = 'null' THEN RETURN p_default; END IF;
  v_txt := p_val #>> '{}';
  IF v_txt ~ '^-?[0-9]{1,9}$' THEN
    RETURN v_txt::integer;
  END IF;
  RETURN p_default;
EXCEPTION WHEN OTHERS THEN
  RETURN p_default;
END;
$function$;

CREATE OR REPLACE FUNCTION clouddrive._safe_json_bool(p_val JSONB, p_default BOOLEAN DEFAULT false)
RETURNS BOOLEAN
LANGUAGE plpgsql
IMMUTABLE
SET search_path TO 'clouddrive', 'pg_temp'
AS $function$
DECLARE
  v_txt TEXT;
BEGIN
  IF p_val IS NULL OR jsonb_typeof(p_val) = 'null' THEN RETURN p_default; END IF;
  IF jsonb_typeof(p_val) = 'boolean' THEN RETURN (p_val)::boolean; END IF;
  v_txt := lower(coalesce(p_val #>> '{}', ''));
  IF v_txt = 'true' THEN RETURN true; END IF;
  IF v_txt = 'false' THEN RETURN false; END IF;
  RETURN p_default;
EXCEPTION WHEN OTHERS THEN
  RETURN p_default;
END;
$function$;

REVOKE ALL ON FUNCTION clouddrive._safe_json_int(JSONB, INTEGER) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION clouddrive._safe_json_bool(JSONB, BOOLEAN) FROM PUBLIC, anon, authenticated;

-- 8. Atomic Ingestion RPC: record_web_event (locked session ownership + safe casts)
CREATE OR REPLACE FUNCTION clouddrive.record_web_event(
  p_payload JSONB,
  p_ip_hash TEXT
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'clouddrive', 'pg_temp'
AS $function$
DECLARE
  v_now TIMESTAMPTZ := now();
  v_today DATE := (v_now AT TIME ZONE 'UTC')::date;
  v_visitor TEXT := lower(coalesce(p_payload->>'visitor_hash', ''));
  v_session TEXT := lower(coalesce(p_payload->>'session_hash', ''));
  v_event TEXT := lower(coalesce(p_payload->>'event_name', ''));
  v_category TEXT := lower(coalesce(p_payload->>'category', 'engagement'));
  v_target TEXT := left(nullif(p_payload->>'target', ''), 120);
  v_path TEXT := left(coalesce(nullif(p_payload->>'path', ''), '/'), 200);
  v_props JSONB := CASE WHEN jsonb_typeof(p_payload->'props') = 'object' THEN p_payload->'props' ELSE '{}'::jsonb END;
  v_os TEXT := left(coalesce(nullif(p_payload->>'os_family', ''), 'unknown'), 32);
  v_os_ver TEXT := left(nullif(p_payload->>'os_version', ''), 24);
  v_browser TEXT := left(coalesce(nullif(p_payload->>'browser_family', ''), 'unknown'), 32);
  v_browser_ver TEXT := left(nullif(p_payload->>'browser_version', ''), 24);
  v_device TEXT := lower(coalesce(nullif(p_payload->>'device_type', ''), 'desktop'));
  v_gpu TEXT := lower(coalesce(nullif(p_payload->>'gpu_tier', ''), 'unknown'));
  v_screen TEXT := left(nullif(p_payload->>'screen_bucket', ''), 24);
  v_viewport TEXT := left(nullif(p_payload->>'viewport_bucket', ''), 24);
  v_lang TEXT := left(nullif(p_payload->>'language', ''), 24);
  v_tz TEXT := left(nullif(p_payload->>'timezone', ''), 64);
  v_country TEXT := upper(left(nullif(p_payload->>'country_code', ''), 8));
  v_region TEXT := left(nullif(p_payload->>'region', ''), 64);
  v_ref_host TEXT := left(nullif(p_payload->>'referrer_host', ''), 120);
  v_ref_path TEXT := left(nullif(p_payload->>'referrer_path', ''), 200);
  v_utm_src TEXT := left(nullif(p_payload->>'utm_source', ''), 64);
  v_utm_med TEXT := left(nullif(p_payload->>'utm_medium', ''), 64);
  v_utm_cmp TEXT := left(nullif(p_payload->>'utm_campaign', ''), 96);
  v_utm_trm TEXT := left(nullif(p_payload->>'utm_term', ''), 96);
  v_utm_cnt TEXT := left(nullif(p_payload->>'utm_content', ''), 96);
  v_theme TEXT := left(nullif(p_payload->>'theme', ''), 48);
  v_conn TEXT := left(nullif(p_payload->>'connection_type', ''), 16);
  v_reduced BOOLEAN := clouddrive._safe_json_bool(p_payload->'reduced_motion', false);
  v_is_bot BOOLEAN := clouddrive._safe_json_bool(p_payload->'is_bot', false);
  v_matched BOOLEAN := clouddrive._safe_json_bool(v_props->'matched', false);
  v_scroll SMALLINT := GREATEST(0, LEAST(100, clouddrive._safe_json_int(p_payload->'scroll_pct', 0)))::smallint;
  v_dur INTEGER := GREATEST(0, LEAST(86400, clouddrive._safe_json_int(p_payload->'duration_sec', 0)));
  v_returning BOOLEAN := false;
  v_session_owner TEXT;
  v_prev_dur INTEGER := 0;
  v_session_pv INTEGER := 0;
  v_asset_kind TEXT;
  v_verify_asset TEXT;
BEGIN
  IF p_ip_hash IS NULL OR p_ip_hash !~ '^[a-f0-9]{64}$' THEN
    RETURN jsonb_build_object('ok', false, 'reason', 'invalid_client');
  END IF;

  -- Sliding abuse limits run FIRST before any validation/table lookups
  IF NOT clouddrive._bump_limit('webm:' || p_ip_hash, 60, 120) THEN
    RETURN jsonb_build_object('ok', false, 'limited', true, 'reason', 'ip_minute');
  END IF;

  IF NOT clouddrive._bump_limit('webh:' || p_ip_hash, 3600, 1500) THEN
    RETURN jsonb_build_object('ok', false, 'limited', true, 'reason', 'ip_hour');
  END IF;

  IF v_visitor !~ '^[a-f0-9]{64}$' OR v_session !~ '^[a-f0-9]{64}$' THEN
    RETURN jsonb_build_object('ok', false, 'reason', 'invalid_hash');
  END IF;

  IF v_event !~ '^[a-z0-9_]{2,48}$' THEN
    RETURN jsonb_build_object('ok', false, 'reason', 'invalid_event');
  END IF;

  IF v_category NOT IN ('navigation', 'demo', 'download', 'media', 'engagement', 'theme', 'security', 'system') THEN
    v_category := 'engagement';
  END IF;

  IF v_device NOT IN ('desktop', 'mobile', 'tablet', 'bot', 'unknown') THEN
    v_device := 'unknown';
  END IF;

  IF v_gpu NOT IN ('high', 'balanced', 'low', 'none', 'unknown') THEN
    v_gpu := 'unknown';
  END IF;

  IF pg_column_size(v_props) > 2048 THEN
    v_props := '{}'::jsonb;
  END IF;

  -- Lock existing session row if present & prevent cross-visitor session hijack
  SELECT visitor_hash, duration_sec
  INTO v_session_owner, v_prev_dur
  FROM clouddrive.web_sessions
  WHERE session_hash = v_session
  FOR UPDATE;

  IF v_session_owner IS NOT NULL AND v_session_owner <> v_visitor THEN
    RETURN jsonb_build_object('ok', false, 'reason', 'session_mismatch');
  END IF;
  v_prev_dur := coalesce(v_prev_dur, 0);

  SELECT EXISTS(
    SELECT 1 FROM clouddrive.web_visitors WHERE visitor_hash = v_visitor
  ) INTO v_returning;

  INSERT INTO clouddrive.web_visitors (
    visitor_hash, first_seen_at, last_seen_at, visit_count, active_days, last_active_day,
    first_referrer_host, first_utm_source, first_utm_medium, first_utm_campaign, first_utm_term, first_utm_content,
    os_family, os_version, browser_family, browser_version, device_type, gpu_tier,
    screen_bucket, viewport_bucket, language, timezone, country_code, region,
    preferred_theme, reduced_motion,
    has_downloaded, has_used_demo, has_verified_sha256,
    total_events, total_downloads, total_duration_sec, is_bot
  ) VALUES (
    v_visitor, v_now, v_now, 1, 1, v_today,
    v_ref_host, v_utm_src, v_utm_med, v_utm_cmp, v_utm_trm, v_utm_cnt,
    v_os, v_os_ver, v_browser, v_browser_ver, v_device, v_gpu,
    v_screen, v_viewport, v_lang, v_tz, v_country, v_region,
    v_theme, v_reduced,
    (v_event = 'download_click'),
    (v_category = 'demo'),
    (v_event = 'sha256_verify' AND v_matched),
    1,
    CASE WHEN v_event = 'download_click' THEN 1 ELSE 0 END,
    v_dur,
    v_is_bot
  )
  ON CONFLICT (visitor_hash) DO UPDATE SET
    last_seen_at = v_now,
    active_days = clouddrive.web_visitors.active_days + CASE WHEN clouddrive.web_visitors.last_active_day < v_today THEN 1 ELSE 0 END,
    last_active_day = GREATEST(clouddrive.web_visitors.last_active_day, v_today),
    os_family = COALESCE(NULLIF(v_os, 'unknown'), clouddrive.web_visitors.os_family),
    browser_family = COALESCE(NULLIF(v_browser, 'unknown'), clouddrive.web_visitors.browser_family),
    device_type = COALESCE(NULLIF(v_device, 'unknown'), clouddrive.web_visitors.device_type),
    gpu_tier = CASE WHEN v_gpu <> 'unknown' THEN v_gpu ELSE clouddrive.web_visitors.gpu_tier END,
    country_code = COALESCE(v_country, clouddrive.web_visitors.country_code),
    region = COALESCE(v_region, clouddrive.web_visitors.region),
    preferred_theme = COALESCE(v_theme, clouddrive.web_visitors.preferred_theme),
    reduced_motion = v_reduced,
    has_downloaded = clouddrive.web_visitors.has_downloaded OR (v_event = 'download_click'),
    has_used_demo = clouddrive.web_visitors.has_used_demo OR (v_category = 'demo'),
    has_verified_sha256 = clouddrive.web_visitors.has_verified_sha256 OR (v_event = 'sha256_verify' AND v_matched),
    total_events = clouddrive.web_visitors.total_events + 1,
    total_downloads = clouddrive.web_visitors.total_downloads + CASE WHEN v_event = 'download_click' THEN 1 ELSE 0 END,
    total_duration_sec = clouddrive.web_visitors.total_duration_sec + GREATEST(0, v_dur - v_prev_dur);

  INSERT INTO clouddrive.web_sessions (
    session_hash, visitor_hash, started_at, last_event_at, duration_sec, page_views, max_scroll_pct,
    landing_path, referrer_host, referrer_path, utm_source, utm_medium, utm_campaign, utm_term, utm_content,
    os_family, browser_family, device_type, country_code, region,
    initial_theme, final_theme, connection_type, is_returning, is_bot
  ) VALUES (
    v_session, v_visitor, v_now, v_now, v_dur,
    CASE WHEN v_event = 'page_view' THEN 1 ELSE 0 END,
    v_scroll,
    v_path, v_ref_host, v_ref_path, v_utm_src, v_utm_med, v_utm_cmp, v_utm_trm, v_utm_cnt,
    v_os, v_browser, v_device, v_country, v_region,
    v_theme, v_theme, v_conn, v_returning, v_is_bot
  )
  ON CONFLICT (session_hash) DO UPDATE SET
    last_event_at = v_now,
    duration_sec = GREATEST(clouddrive.web_sessions.duration_sec, v_dur),
    page_views = clouddrive.web_sessions.page_views + CASE WHEN v_event = 'page_view' THEN 1 ELSE 0 END,
    max_scroll_pct = GREATEST(clouddrive.web_sessions.max_scroll_pct, v_scroll),
    final_theme = COALESCE(v_theme, clouddrive.web_sessions.final_theme),
    country_code = COALESCE(v_country, clouddrive.web_sessions.country_code)
  RETURNING page_views INTO v_session_pv;

  -- Atomic returning visit increment (only on first page_view of a new session)
  IF v_returning AND v_event = 'page_view' AND v_session_pv = 1 THEN
    UPDATE clouddrive.web_visitors
    SET visit_count = visit_count + 1
    WHERE visitor_hash = v_visitor;
  END IF;

  INSERT INTO clouddrive.web_events (
    created_at, session_hash, visitor_hash, event_name, category, target, path, props
  ) VALUES (
    v_now, v_session, v_visitor, v_event, v_category, v_target, v_path, v_props
  );

  IF v_event = 'download_click' THEN
    v_asset_kind := lower(coalesce(v_props->>'asset_kind', 'other'));
    IF v_asset_kind NOT IN ('win_zip', 'win_exe', 'linux_tar', 'android_apk', 'checksum', 'other') THEN
      v_asset_kind := 'other';
    END IF;

    INSERT INTO clouddrive.web_downloads (
      created_at, session_hash, visitor_hash, release_tag, asset_name, asset_kind,
      source_section, visitor_os, device_type, country_code, referrer_host, utm_source, utm_campaign
    ) VALUES (
      v_now, v_session, v_visitor,
      left(coalesce(nullif(v_props->>'release_tag', ''), 'unknown'), 32),
      left(coalesce(nullif(v_props->>'asset_name', ''), coalesce(v_target, 'unknown')), 120),
      v_asset_kind,
      left(coalesce(nullif(v_props->>'source_section', ''), 'downloads_hub'), 48),
      v_os, v_device, v_country, v_ref_host, v_utm_src, v_utm_cmp
    );
  END IF;

  IF v_event = 'sha256_verify' AND v_matched THEN
    v_verify_asset := left(coalesce(nullif(v_props->>'asset_name', ''), ''), 120);
    IF v_verify_asset <> '' THEN
      UPDATE clouddrive.web_downloads
      SET verified_sha256 = true
      WHERE session_hash = v_session
        AND asset_name = v_verify_asset;
    END IF;
  END IF;

  RETURN jsonb_build_object('ok', true);
END;
$function$;

REVOKE ALL ON FUNCTION clouddrive.record_web_event(JSONB, TEXT) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION clouddrive.record_web_event(JSONB, TEXT) TO service_role;

-- 9. Future Admin Portal Overview RPC (consistent bot + excluded filtering)
CREATE OR REPLACE FUNCTION clouddrive.get_web_admin_overview(p_days INTEGER DEFAULT 30)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'clouddrive', 'pg_temp'
AS $function$
DECLARE
  v_days INTEGER := GREATEST(1, LEAST(365, coalesce(p_days, 30)));
  v_since TIMESTAMPTZ := now() - make_interval(days => v_days);
BEGIN
  RETURN jsonb_build_object(
    'window_days', v_days,
    'unique_visitors', (
      SELECT count(*) FROM clouddrive.web_visitors
      WHERE last_seen_at >= v_since AND NOT is_bot AND NOT is_excluded
    ),
    'returning_visitors', (
      SELECT count(*) FROM clouddrive.web_visitors
      WHERE last_seen_at >= v_since AND active_days >= 2 AND NOT is_bot AND NOT is_excluded
    ),
    'sessions', (
      SELECT count(*) FROM clouddrive.web_sessions s
      JOIN clouddrive.web_visitors v ON v.visitor_hash = s.visitor_hash
      WHERE s.started_at >= v_since AND NOT s.is_bot AND NOT v.is_bot AND NOT v.is_excluded
    ),
    'page_views', (
      SELECT coalesce(sum(s.page_views), 0) FROM clouddrive.web_sessions s
      JOIN clouddrive.web_visitors v ON v.visitor_hash = s.visitor_hash
      WHERE s.started_at >= v_since AND NOT s.is_bot AND NOT v.is_bot AND NOT v.is_excluded
    ),
    'demo_users', (
      SELECT count(*) FROM clouddrive.web_visitors
      WHERE last_seen_at >= v_since AND has_used_demo AND NOT is_bot AND NOT is_excluded
    ),
    'download_clicks', (
      SELECT count(*) FROM clouddrive.web_downloads d
      JOIN clouddrive.web_visitors v ON v.visitor_hash = d.visitor_hash
      WHERE d.created_at >= v_since AND NOT v.is_bot AND NOT v.is_excluded
    ),
    'sha256_verifications', (
      SELECT count(*) FROM clouddrive.web_events e
      JOIN clouddrive.web_visitors v ON v.visitor_hash = e.visitor_hash
      WHERE e.created_at >= v_since AND e.event_name = 'sha256_verify' AND NOT v.is_bot AND NOT v.is_excluded
    ),
    'downloads_by_kind', (
      SELECT coalesce(jsonb_object_agg(asset_kind, cnt), '{}'::jsonb)
      FROM (
        SELECT d.asset_kind, count(*) AS cnt
        FROM clouddrive.web_downloads d
        JOIN clouddrive.web_visitors v ON v.visitor_hash = d.visitor_hash
        WHERE d.created_at >= v_since AND NOT v.is_bot AND NOT v.is_excluded
        GROUP BY d.asset_kind
      ) x
    ),
    'top_countries', (
      SELECT coalesce(jsonb_agg(row_to_json(c)), '[]'::jsonb)
      FROM (
        SELECT coalesce(country_code, 'UNK') AS country, count(*) AS visitors
        FROM clouddrive.web_visitors
        WHERE last_seen_at >= v_since AND NOT is_bot AND NOT is_excluded
        GROUP BY 1 ORDER BY 2 DESC LIMIT 12
      ) c
    ),
    'top_referrers', (
      SELECT coalesce(jsonb_agg(row_to_json(r)), '[]'::jsonb)
      FROM (
        SELECT coalesce(s.referrer_host, 'direct') AS referrer, count(*) AS sessions
        FROM clouddrive.web_sessions s
        JOIN clouddrive.web_visitors v ON v.visitor_hash = s.visitor_hash
        WHERE s.started_at >= v_since AND NOT s.is_bot AND NOT v.is_bot AND NOT v.is_excluded
        GROUP BY 1 ORDER BY 2 DESC LIMIT 12
      ) r
    ),
    'top_themes', (
      SELECT coalesce(jsonb_agg(row_to_json(t)), '[]'::jsonb)
      FROM (
        SELECT coalesce(preferred_theme, 'GraphiteMonoDark') AS theme, count(*) AS visitors
        FROM clouddrive.web_visitors
        WHERE last_seen_at >= v_since AND NOT is_bot AND NOT is_excluded
        GROUP BY 1 ORDER BY 2 DESC LIMIT 10
      ) t
    ),
    'os_breakdown', (
      SELECT coalesce(jsonb_object_agg(os_family, cnt), '{}'::jsonb)
      FROM (
        SELECT os_family, count(*) AS cnt
        FROM clouddrive.web_visitors
        WHERE last_seen_at >= v_since AND NOT is_bot AND NOT is_excluded
        GROUP BY os_family
      ) o
    )
  );
END;
$function$;

REVOKE ALL ON FUNCTION clouddrive.get_web_admin_overview(INTEGER) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION clouddrive.get_web_admin_overview(INTEGER) TO service_role;

-- 10. Retention Pruner & Daily Rollup Helper
CREATE OR REPLACE FUNCTION clouddrive.prune_web_analytics(p_retain_days INTEGER DEFAULT 90)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'clouddrive', 'pg_temp'
AS $function$
DECLARE
  v_days INTEGER := GREATEST(7, LEAST(730, coalesce(p_retain_days, 90)));
  v_cutoff TIMESTAMPTZ := now() - make_interval(days => v_days);
  v_events_deleted BIGINT := 0;
  v_sessions_deleted BIGINT := 0;
BEGIN
  DELETE FROM clouddrive.web_events WHERE created_at < v_cutoff;
  GET DIAGNOSTICS v_events_deleted = ROW_COUNT;

  DELETE FROM clouddrive.web_sessions WHERE last_event_at < v_cutoff;
  GET DIAGNOSTICS v_sessions_deleted = ROW_COUNT;

  RETURN jsonb_build_object(
    'ok', true,
    'retain_days', v_days,
    'events_deleted', v_events_deleted,
    'sessions_deleted', v_sessions_deleted
  );
END;
$function$;

REVOKE ALL ON FUNCTION clouddrive.prune_web_analytics(INTEGER) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION clouddrive.prune_web_analytics(INTEGER) TO service_role;

COMMIT;

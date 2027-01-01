// Supabase Edge Function: clouddrive-web-track
// Privacy-conscious website analytics collector for NS Cloud Drive (future single-supervisor Admin Portal).
// Targets isolated Postgres schema: clouddrive (RLS enabled, service_role only).
// - Never stores raw client IPs (day-rotated salted SHA-256 hash strictly for rate limiting).
// - Trusts ONLY Cloudflare edge geo headers (cf-ipcountry, cf-region) — never client-supplied geo.
// - Enforces streaming byte cap (<= 4 KB) and honors DNT & Sec-GPC.

import { serve } from "https://deno.land/std@0.177.0/http/server.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2.49.1";

const MAX_BODY_BYTES = 4096;
const BOT_UA_RE =
  /(bot|crawl|spider|slurp|headlesschrome|playwright|puppeteer|lighthouse|curl\/|wget\/|python-requests|go-http-client|axios|undici|node-fetch|postmanruntime|insomnia|httpie|scrapy|selenium|semrush|ahrefs)/i;

const ALLOWED_ORIGINS = new Set([
  "https://clouddrive.naborajs.me",
  "http://localhost:5173",
  "http://127.0.0.1:4173",
  "http://127.0.0.1:5173",
]);

function corsHeadersFor(req: Request): Record<string, string> {
  const origin = req.headers.get("origin") || "";
  const allowed = ALLOWED_ORIGINS.has(origin) ? origin : "https://clouddrive.naborajs.me";
  return {
    "Access-Control-Allow-Origin": allowed,
    "Access-Control-Allow-Methods": "POST, OPTIONS",
    "Access-Control-Allow-Headers": "content-type, apikey, authorization, x-client-info",
    "Access-Control-Max-Age": "86400",
    Vary: "Origin",
  };
}

function jsonResponse(req: Request, body: Record<string, unknown>, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: {
      ...corsHeadersFor(req),
      "Content-Type": "application/json; charset=utf-8",
      "Cache-Control": "no-store",
      "X-Content-Type-Options": "nosniff",
    },
  });
}

async function sha256Hex(input: string): Promise<string> {
  const data = new TextEncoder().encode(input);
  const digest = await crypto.subtle.digest("SHA-256", data);
  return Array.from(new Uint8Array(digest))
    .map((b) => b.toString(16).padStart(2, "0"))
    .join("");
}

function getClientIp(req: Request): string {
  const cfIp = req.headers.get("cf-connecting-ip");
  if (cfIp) return cfIp.trim();
  const realIp = req.headers.get("x-real-ip");
  if (realIp) return realIp.trim();
  const xff = req.headers.get("x-forwarded-for");
  if (xff) return xff.split(",")[0].trim();
  return "unknown";
}

function safeHeader(req: Request, name: string, maxLen: number): string | null {
  const v = req.headers.get(name);
  if (!v) return null;
  const cleaned = v.trim();
  return cleaned.length > 0 ? cleaned.slice(0, maxLen) : null;
}

async function readBoundedText(req: Request, maxBytes: number): Promise<string | null> {
  const contentLength = Number(req.headers.get("content-length") || "0");
  if (contentLength > maxBytes) return null;
  if (!req.body) return "";

  const reader = req.body.getReader();
  const chunks: Uint8Array[] = [];
  let total = 0;

  while (true) {
    const { done, value } = await reader.read();
    if (done) break;
    total += value.byteLength;
    if (total > maxBytes) {
      await reader.cancel().catch(() => undefined);
      return null;
    }
    chunks.push(value);
  }

  const merged = new Uint8Array(total);
  let offset = 0;
  for (const chunk of chunks) {
    merged.set(chunk, offset);
    offset += chunk.byteLength;
  }
  return new TextDecoder().decode(merged);
}

serve(async (req: Request) => {
  if (req.method === "OPTIONS") {
    return new Response(null, { status: 204, headers: corsHeadersFor(req) });
  }

  if (req.method !== "POST") {
    return jsonResponse(req, { ok: false, error: "method_not_allowed" }, 405);
  }

  // Respect Do Not Track & Global Privacy Control
  if (req.headers.get("dnt") === "1" || req.headers.get("sec-gpc") === "1") {
    return jsonResponse(req, { ok: true, skipped: "privacy_signal" }, 200);
  }

  const contentType = (req.headers.get("content-type") || "").toLowerCase();
  if (!contentType.includes("application/json")) {
    return jsonResponse(req, { ok: false, error: "unsupported_media_type" }, 415);
  }

  const rawText = await readBoundedText(req, MAX_BODY_BYTES);
  if (rawText === null || rawText.length === 0) {
    return jsonResponse(req, { ok: false, error: "invalid_payload_size" }, 413);
  }

  let parsed: Record<string, unknown>;
  try {
    const obj = JSON.parse(rawText);
    if (!obj || typeof obj !== "object" || Array.isArray(obj)) {
      return jsonResponse(req, { ok: false, error: "invalid_json" }, 400);
    }
    parsed = obj as Record<string, unknown>;
  } catch {
    return jsonResponse(req, { ok: false, error: "invalid_json" }, 400);
  }

  const supabaseUrl = Deno.env.get("SUPABASE_URL");
  const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  if (!supabaseUrl || !serviceKey) {
    return jsonResponse(req, { ok: false, error: "service_unavailable" }, 503);
  }

  const ua = req.headers.get("user-agent") || "";
  const isBot = BOT_UA_RE.test(ua);

  const dayBucket = new Date().toISOString().slice(0, 10);
  const salt = Deno.env.get("RATE_LIMIT_SALT") || serviceKey.slice(-24);
  const ipHash = await sha256Hex(`${salt}:${dayBucket}:${getClientIp(req)}`);

  // Trust ONLY edge-injected geo headers (drop any client-supplied geo fields)
  const enrichedPayload: Record<string, unknown> = {
    ...parsed,
    is_bot: isBot || parsed.is_bot === true,
    country_code: safeHeader(req, "cf-ipcountry", 8),
    region: safeHeader(req, "cf-region", 64),
  };

  const supabase = createClient(supabaseUrl, serviceKey, {
    db: { schema: "clouddrive" },
    auth: { persistSession: false, autoRefreshToken: false },
  });

  const { data, error } = await supabase.rpc("record_web_event", {
    p_payload: enrichedPayload,
    p_ip_hash: ipHash,
  });

  if (error) {
    console.error("clouddrive-web-track rpc error:", error.message);
    return jsonResponse(req, { ok: false, error: "server_error" }, 500);
  }

  const result = (data && typeof data === "object" ? data : {}) as Record<string, unknown>;
  if (result.limited === true) {
    return jsonResponse(req, { ok: false, error: "rate_limited" }, 429);
  }
  if (result.ok !== true) {
    return jsonResponse(req, { ok: false, error: "rejected" }, 400);
  }

  return jsonResponse(req, { ok: true }, 200);
});

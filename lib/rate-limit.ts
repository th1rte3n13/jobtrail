import "server-only";
import { createHmac } from "node:crypto";
import { headers } from "next/headers";
import type { createClient } from "@/lib/supabase/server";

// The limits themselves live in supabase/migrations/002_rate_limits.sql.

type SupabaseServerClient = Awaited<ReturnType<typeof createClient>>;
export type RateLimitResult = "allowed" | "limited" | "error";

// Advert reader: records one read for the signed-in user, unless they are over their limit.
export async function claimAdvertParse(
  supabase: SupabaseServerClient,
): Promise<RateLimitResult> {
  const { data, error } = await supabase.rpc("claim_advert_parse");
  if (error) {
    console.error("[rate-limit] claim_advert_parse failed", {
      code: error.code,
      message: error.message,
    });
    return "error";
  }
  return data === true ? "allowed" : "limited";
}

// The visitor's IP. On Vercel these headers are set by the platform and can't be faked by the browser.
async function clientIp(): Promise<string> {
  const requestHeaders = await headers();
  return (
    requestHeaders.get("x-real-ip") ??
    requestHeaders.get("x-forwarded-for")?.split(",")[0]?.trim() ??
    "unknown"
  );
}

// Keyed hashes, so the database never stores emails or IPs, and keys can't be forged without the secret.
async function loginKeys(email: string) {
  const secret = process.env.RATE_LIMIT_SECRET;
  if (!secret) {
    console.error("[rate-limit] RATE_LIMIT_SECRET is not set");
    return null;
  }
  const ip = await clientIp();
  const hash = (value: string) => createHmac("sha256", secret).update(value).digest("hex");
  return {
    p_account_key: hash(`account:${email.trim().toLowerCase()}|ip:${ip}`),
    p_ip_key: hash(`ip:${ip}`),
  };
}

export async function checkLoginAllowed(
  supabase: SupabaseServerClient,
  email: string,
): Promise<RateLimitResult> {
  const keys = await loginKeys(email);
  if (!keys) return "error";

  const { data, error } = await supabase.rpc("login_attempt_allowed", keys);
  if (error) {
    console.error("[rate-limit] login_attempt_allowed failed", {
      code: error.code,
      message: error.message,
    });
    return "error";
  }
  return data === true ? "allowed" : "limited";
}

export async function recordLoginFailure(
  supabase: SupabaseServerClient,
  email: string,
): Promise<void> {
  const keys = await loginKeys(email);
  if (!keys) return;

  const { error } = await supabase.rpc("record_login_failure", keys);
  if (error) {
    console.error("[rate-limit] record_login_failure failed", {
      code: error.code,
      message: error.message,
    });
  }
}

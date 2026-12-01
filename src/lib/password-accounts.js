import "server-only";
import { randomBytes } from "node:crypto";
import { createAdminClient } from "@/lib/supabase/admin";

// Email + password accounts are created without proving the inbox (no code, Chirag 2026-11-14). So someone
// could create an account for another person's email before they sign up. Guard: the first time the inbox is
// really proven (Google, email code/link, password-reset link), a password set before that is replaced with a
// random one, and the owner sets their own in Profile. Only accounts flagged password_unverified are touched.
const PROVEN = new Set(["oauth", "otp", "magiclink", "email/signup", "recovery", "invite", "email_change"]);

export async function settleUnverifiedPassword(supabase) {
  const { data } = await supabase.auth.getClaims();
  const c = data?.claims;
  const meta = c?.app_metadata ?? {};
  if (!c?.sub || (!meta.password_unverified && !meta.phone_unproven)) return false;
  const methods = (c.amr ?? []).map((a) => a?.method);
  const proven = methods.some((m) => PROVEN.has(m));
  // A WhatsApp code (phone OTP) for this very number proves the login phone.
  const phoneProven = methods.includes("otp") && Boolean(c.phone);
  if (!proven && !phoneProven) return false;
  const admin = createAdminClient();
  // Read the live flags (the token can be older than a change made a moment ago).
  const { data: live } = await admin.auth.admin.getUserById(c.sub);
  const u = live?.user;
  if (!u) return false;
  const changes = { app_metadata: { ...u.app_metadata } };
  let changed = false;
  if (proven && u.app_metadata?.password_unverified) {
    changes.password = randomBytes(24).toString("base64url");
    changes.app_metadata.password_unverified = false;
    changed = true;
  }
  if (phoneProven && u.app_metadata?.phone_unproven && tenDigits(c.phone) && tenDigits(c.phone) === tenDigits(u.phone)) {
    changes.app_metadata.phone_unproven = false;
    changed = true;
  }
  if (!changed) return false;
  const { error } = await admin.auth.admin.updateUserById(c.sub, changes);
  if (error) console.error("account settle failed", error.message);
  return !error;
}
const tenDigits = (p) => String(p || "").replace(/\D/g, "").slice(-10);

// A temporary password Studio reads out to a parent (forgot password on a phone account, until WhatsApp codes).
export function tempPassword() {
  const words = ["mango", "river", "tiger", "cloud", "lotus", "coral", "pearl", "amber", "maple", "comet"];
  const pick = () => words[randomBytes(1)[0] % words.length];
  return `${pick()}-${pick()}-${String(randomBytes(2).readUInt16BE() % 10000).padStart(4, "0")}`;
}

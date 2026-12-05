import { NextResponse } from "next/server";
import { randomBytes } from "node:crypto";
import { readJson } from "@/lib/body";
import { createAdminClient } from "@/lib/supabase/admin";
import { claimValid } from "@/lib/guest-pay";

// POST /api/guest-account { payment_id, claim } → { phone, password } | { exists: true }
// Just paid on /pay (claim token from guest-verify): open a NEW account on the paid number without a WhatsApp
// code, so the parent fills in the details straight away (Chirag 2026-12-05). The browser signs in with the
// one-time random password (never shown). The number stays phone_unproven until the code at the end, so
// claim_purchases never unlocks anything by this number; /api/guest-unlock unlocks only this payment.
// A number that already has an account is never opened this way: { exists } → normal sign-in with a code.
export const dynamic = "force-dynamic";
const say = (status, error) => NextResponse.json({ error }, { status });

export async function POST(request) {
  const { tooBig, body } = await readJson(request, 1_000);
  if (tooBig) return say(413, "Too much data.");
  const paymentId = String(body?.payment_id || "");
  if (!/^pay_[A-Za-z0-9]{6,30}$/.test(paymentId) || !claimValid(paymentId, body?.claim)) return say(403, "This link has expired. Sign in with your number instead.");

  const admin = createAdminClient();
  const { data: purchase } = await admin.from("purchases").select("id, phone, status").eq("reference", paymentId).maybeSingle();
  if (!purchase?.phone || purchase.status !== "pending") return NextResponse.json({ exists: true });
  const phone = purchase.phone.replace(/\D/g, ""); // 91XXXXXXXXXX

  const password = randomBytes(24).toString("base64url");
  const { error } = await admin.auth.admin.createUser({
    phone, phone_confirm: true, password,
    app_metadata: { phone_unproven: true, guest_payment: paymentId, signup: "pay-page" },
  });
  if (error) {
    // Already an account on this number (a sibling, or signed up before): it opens only with a WhatsApp code.
    if (/already|registered|exists|duplicate/i.test(error.message)) return NextResponse.json({ exists: true });
    console.error("guest account failed", error.status, error.message);
    return say(500, "Couldn't set up the account. Try again in a minute.");
  }
  return NextResponse.json({ phone: `+${phone}`, password });
}

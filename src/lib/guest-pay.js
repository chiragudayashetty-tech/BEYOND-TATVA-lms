import "server-only";
import { createAdminClient } from "@/lib/supabase/admin";
import { createHmac, timingSafeEqual } from "node:crypto";
import { COURSE_ID } from "@/lib/catalog";

// Guest checkout on /pay (no login). The payment is recorded against the parent's mobile number and waits
// as a pending purchase; it unlocks when that number signs in with a WhatsApp code (claim_purchases matches a
// verified login phone only), so typing someone else's number can never open their account to the payer.
export const tenDigits = (v) => String(v || "").replace(/\D/g, "").slice(-10);
export const validMobile = (p) => /^[6-9]\d{9}$/.test(p);

// Price in rupees from the database (or a Studio coupon), never from the browser. null = coupon not valid.
export async function guestPrice(code) {
  const admin = createAdminClient();
  if (code) {
    const { data } = await admin.rpc("coupon_price", { p_code: code, p_course: COURSE_ID });
    return Number.isInteger(data) ? data : null;
  }
  const { data } = await admin.from("courses").select("price_inr").eq("id", COURSE_ID).single();
  return Number.isInteger(data?.price_inr) ? data.price_inr : null;
}

// Safe to call many times (verify + webhook): the payment id is the purchase and lead reference.
// Also saves a lead (source "pay-page") so the payer shows in Pipeline before they sign in.
export async function recordGuestPurchase(paymentId, phone, amountPaise) {
  const admin = createAdminClient();
  const result = await admin.rpc("record_purchase", {
    p_reference: paymentId,
    p_phone: `+91${phone}`,
    p_amount_paise: Number.isInteger(amountPaise) ? amountPaise : null,
  });
  const { error } = await admin.rpc("record_lead", {
    p_reference: `pay:${paymentId}`,
    p_phone: `+91${phone}`,
    p_source: "pay-page",
    p_details: { paid: true, payment_id: paymentId, amount_inr: Number.isInteger(amountPaise) ? amountPaise / 100 : null },
  });
  if (error) console.error("guest lead failed", paymentId, error.message); // the payment is what matters
  return result;
}

// Claim token: given only to the browser that paid (guest-verify). With it, /api/guest-account opens a new
// account on the paid number without a WhatsApp code first (Chirag 2026-12-05: details first, code last).
export function claimToken(paymentId) {
  const key = process.env.SUPABASE_SERVICE_ROLE_KEY;
  if (!key || !paymentId) return null;
  return createHmac("sha256", key).update(`guest-claim:${paymentId}`).digest("hex");
}
export function claimValid(paymentId, token) {
  const want = claimToken(String(paymentId || ""));
  if (!want || typeof token !== "string" || token.length !== want.length) return false;
  return timingSafeEqual(Buffer.from(want), Buffer.from(token));
}

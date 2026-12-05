import "server-only";
import { createAdminClient } from "@/lib/supabase/admin";

// Records a payment step for WhatsApp follow-ups (started / paid / failed). Tracking only: it never changes the
// price, the checks or the unlock, and a failure here never breaks a payment (errors are logged, not thrown).
export async function recordAttempt({ orderId, status, studentId = null, phone = null, amountPaise = null, coupon = null, via = "checkout", reason = null }) {
  if (!orderId || !["initiated", "paid", "failed"].includes(status)) return;
  try {
    const digits = String(phone || "").replace(/\D/g, "").slice(-10);
    const { error } = await createAdminClient().rpc("wa_payment_attempt", {
      p_order: String(orderId),
      p_status: status,
      p_student: studentId,
      p_phone: /^[6-9]\d{9}$/.test(digits) ? `+91${digits}` : null,
      p_amount: Number.isInteger(amountPaise) ? amountPaise : null,
      p_coupon: coupon || null,
      p_via: via,
      p_reason: reason ? String(reason).slice(0, 200) : null,
    });
    if (error) console.error("payment attempt not recorded", orderId, status, error.message);
  } catch (e) {
    console.error("payment attempt not recorded", orderId, status, e.message);
  }
}

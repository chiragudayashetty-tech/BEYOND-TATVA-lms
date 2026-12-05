// Where a Razorpay payment came from, for Studio → Enrollments (admin-only, purchases.pay_details).
export function payDetails(p) {
  if (!p || typeof p !== "object") return null;
  const pick = (v) => (typeof v === "string" && v.trim() ? v.trim().slice(0, 120) : null);
  const d = {
    method: pick(p.method),
    vpa: pick(p.vpa ?? p.upi?.vpa),
    upi_app: pick(p.upi?.payer_account_type ?? p.upi?.flow),
    email: pick(p.email),
    contact: pick(p.contact),
    bank: pick(p.bank),
    wallet: pick(p.wallet),
    card_network: pick(p.card?.network),
    card_last4: pick(p.card?.last4),
    card_issuer: pick(p.card?.issuer),
    bank_ref: pick(p.acquirer_data?.rrn ?? p.acquirer_data?.upi_transaction_id ?? p.acquirer_data?.bank_transaction_id),
    paid_at: Number.isInteger(p.created_at) ? new Date(p.created_at * 1000).toISOString() : null,
  };
  return Object.fromEntries(Object.entries(d).filter(([, v]) => v != null));
}

// Saves the details on the purchase with this payment id. Never fails the caller: details are a nice-to-have.
export async function savePayDetails(admin, payment) {
  const details = payDetails(payment);
  if (!payment?.id || !details) return;
  try {
    const { error } = await admin.from("purchases").update({ pay_details: details }).eq("reference", payment.id);
    if (error) console.error("save pay details failed", payment.id, error.message);
  } catch (e) {
    console.error("save pay details failed", payment.id, e.message);
  }
}

import { NextResponse } from "next/server";
import { getSession } from "@/lib/supabase/server";
import { createAdminClient } from "@/lib/supabase/admin";

// POST /api/guest-unlock → { unlocked }
// Called after the details (onboarding). An account opened by /api/guest-account carries the payment it was
// opened for in app_metadata (set by the server, not editable by the user); that payment, and only that one,
// is linked to it, so the course opens before the WhatsApp code is confirmed.
export const dynamic = "force-dynamic";

export async function POST() {
  const { user, profile } = await getSession();
  const paymentId = user?.app_metadata?.guest_payment;
  if (!user || !paymentId || profile?.role !== "student") return NextResponse.json({ unlocked: false });
  const admin = createAdminClient();
  const { data: purchase } = await admin.from("purchases").select("id, status, claimed_by").eq("reference", paymentId).maybeSingle();
  if (purchase?.status === "claimed" && purchase.claimed_by === user.id) return NextResponse.json({ unlocked: true });
  if (purchase?.status !== "pending") return NextResponse.json({ unlocked: false });
  const { error } = await admin.rpc("_grant_purchase", { p_purchase: purchase.id, p_student: user.id, p_matched_by: "phone" });
  if (error) {
    console.error("guest unlock failed", paymentId, error.message);
    return NextResponse.json({ unlocked: false }, { status: 500 });
  }
  return NextResponse.json({ unlocked: true });
}

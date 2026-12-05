import { redirect } from "next/navigation";
import { requireAdmin } from "@/lib/supabase/server";

// Payment reconciliation now lives on Payments (/admin/enrollments).
export default async function ReconcilePage({ searchParams }) {
  await requireAdmin();
  const month = (await searchParams)?.month;
  redirect(month ? `/admin/enrollments?month=${encodeURIComponent(month)}` : "/admin/enrollments");
}

import "server-only";
import { createAdminClient } from "@/lib/supabase/admin";
import { COURSE_ID } from "@/lib/catalog";
import { provenLoginPhone } from "@/lib/pending-purchase";

// "Is this the student?" at sign-up (Chirag 2026-12-05): the workshop / website leads on this account's number,
// so a parent who already gave the child's details taps Yes instead of typing them again.
// Number: the login phone proven by a WhatsApp code (full details), or the number just paid with on /pay
// (/api/guest-account, not proven yet: first name, class and school only, never the full name or parent).
const ten = (p) => String(p || "").replace(/\D/g, "").slice(-10);
const first = (n) => String(n || "").trim().split(/\s+/)[0] || "";

export async function matchNumber(user) {
  const proven = ten(provenLoginPhone(user));
  if (/^[6-9]\d{9}$/.test(proven)) return { ten: proven, full: true };
  const paymentId = user?.app_metadata?.guest_payment;
  if (!paymentId) return null;
  const { data } = await createAdminClient().from("purchases").select("phone").eq("reference", paymentId).maybeSingle();
  const t = ten(data?.phone);
  return /^[6-9]\d{9}$/.test(t) ? { ten: t, full: false } : null;
}

// Leads on that number not yet linked to an account (oldest first).
export async function leadsFor(t) {
  const { data } = await createAdminClient().from("leads")
    .select("id, student_name, parent_name, grade, section, school_name, phone, created_at")
    .eq("course_id", COURSE_ID).is("student_id", null).in("phone", [`+91${t}`, `91${t}`, t])
    .order("created_at").limit(4);
  return (data ?? []).filter((l) => l.student_name?.trim());
}

// What the browser sees. ready = enough to finish sign-up with one tap.
export function leadCard(l, full) {
  const grade = [8, 9, 10].includes(Number(l.grade)) ? Number(l.grade) : null;
  return {
    id: l.id,
    name: full ? l.student_name.trim() : first(l.student_name),
    parent: full ? l.parent_name?.trim() || null : null,
    grade, school: l.school_name?.trim() || null,
    ready: Boolean(grade && l.school_name?.trim() && l.student_name.trim().length >= 2),
  };
}

export async function leadMatches(user) {
  const n = await matchNumber(user);
  if (!n) return { phone: null, leads: [] };
  return { phone: n.ten, leads: (await leadsFor(n.ten)).map((l) => leadCard(l, n.full)) };
}

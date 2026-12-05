import { NextResponse } from "next/server";
import { readJson } from "@/lib/body";
import { createClient, getSession } from "@/lib/supabase/server";
import { createAdminClient } from "@/lib/supabase/admin";
import { leadsFor, matchNumber } from "@/lib/lead-match";

// POST /api/lead-match (signed in, sign-up step "Is this the student?"):
//   { action: "use", lead_id, who, s_phone?, edits? {name, grade, school, parent} } → finishes sign-up from that lead's details (read here, never
//       sent to the browser in full) and links the lead to this account. Consent is the tap on Yes.
//   { action: "link", lead_id }  → after "Edit details": link that lead to the account just set up.
//   { action: "sibling" }        → "Another child": mark this number as siblings so both stay separate.
// Only leads on this account's own number (proven login phone, or the number paid with on /pay).
export const dynamic = "force-dynamic";
const say = (status, error) => NextResponse.json({ error }, { status });

export async function POST(request) {
  const { tooBig, body } = await readJson(request, 1_000);
  if (tooBig) return say(413, "Too much data.");
  const { user, profile } = await getSession();
  if (!user) return say(401, "Please sign in again.");
  const n = await matchNumber(user);
  if (!n) return say(403, "No details found for this number.");
  const admin = createAdminClient();

  if (body?.action === "sibling") {
    const { error } = await admin.from("sibling_phones").upsert({ phone_key: n.ten, marked_by: user.id }, { onConflict: "phone_key" });
    if (error) console.error("sibling mark failed", error.message);
    return NextResponse.json({ ok: true });
  }

  const lead = (await leadsFor(n.ten)).find((l) => l.id === body?.lead_id);
  if (!lead) return say(404, "Those details aren't available any more. Please fill them in.");

  if (body?.action === "use") {
    if (profile) return say(409, "This account is already set up.");
    const who = body?.who === "student" ? "student" : "parent";
    const sPhone = String(body?.s_phone || "").replace(/\D/g, "").slice(-10);
    // edits: what the parent filled in or changed on the short form (only missing or edited fields).
    const e = body?.edits && typeof body.edits === "object" ? body.edits : {};
    const txt = (x, max = 120) => (typeof x === "string" && x.trim().length >= 2 ? x.trim().slice(0, max) : null);
    const grade = [8, 9, 10].includes(Number(e.grade)) ? Number(e.grade) : Number(lead.grade);
    const supabase = await createClient();
    const { error } = await supabase.rpc("complete_onboarding", {
      p_role: "student", p_full_name: txt(e.name) || lead.student_name.trim(), p_grade: grade,
      p_guardian_name: txt(e.parent) || lead.parent_name?.trim() || "Parent", p_guardian_phone: `+91${n.ten}`,
      p_student_phone: /^[6-9]\d{9}$/.test(sPhone) && sPhone !== n.ten ? sPhone : null,
      p_school_name: txt(e.school, 200) || lead.school_name?.trim() || null, p_signed_up_by: who, p_consent: true,
    });
    if (error) return say(400, error.message);
  } else if (body?.action !== "link" || !profile) {
    return say(400, "Unknown action.");
  }
  const { error: linkError } = await admin.from("leads").update({ student_id: user.id, updated_source: "studio" }).eq("id", lead.id).is("student_id", null);
  if (linkError) console.error("lead link failed", lead.id, linkError.message);
  return NextResponse.json({ ok: true });
}

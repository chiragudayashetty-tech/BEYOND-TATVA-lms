import Link from "next/link";
import PersonLink from "../PersonLink";
import { UserCheck } from "lucide-react";
import Shell from "@/components/shell/Shell";
import { Badge, Card, Empty, PageTitle } from "@/components/ui";
import { adminPage } from "@/lib/supabase/server";
import { fetchAll } from "@/lib/fetch-all";
import { AddEnrollment, ApproveButton, AssignForm, RevokeButton } from "./EnrollmentForms";
import Coupons from "./Coupons";
import MoreNotice from "../MoreNotice";

export const metadata = { title: "Enrollments · Studio · Beyond Tatva" };

const tone = { claimed: "success", pending: "warning", revoked: "danger" };
const label = { claimed: "Unlocked", pending: "Waiting for sign-in", revoked: "Refunded" };
const how = { email: "email", phone: "login phone", parent_phone: "parent phone", admin: "by you" };
const date = (t) => new Date(t).toLocaleDateString("en-IN", { day: "numeric", month: "short", timeZone: "Asia/Kolkata" });

export default async function EnrollmentsPage({ searchParams }) {
  const show = Math.min(Math.max(Number((await searchParams)?.show) || 500, 500), 5000);
  const { rows, students, coupons } = await adminPage(async (supabase) => {
    const [{ data: rows }, { data: students }, { data: coupons }] = await Promise.all([
      supabase.from("purchases").select("*").order("created_at", { ascending: false }).limit(show + 1),
      fetchAll((a, b) => supabase.from("profiles").select("id, full_name, guardian_phone").eq("role", "student").order("full_name").order("id").range(a, b)),
      supabase.from("coupons").select("id, code, price_inr, valid_from, valid_until, active").order("created_at", { ascending: false }).limit(20),
    ]);
    return { rows, students, coupons };
  });
  const name = Object.fromEntries((students ?? []).map((s) => [s.id, s.full_name]));
  const phone = Object.fromEntries((students ?? []).map((s) => [s.id, s.guardian_phone]));
  const more = (rows ?? []).length > show;
  const list = (rows ?? []).slice(0, show);
  const count = (st) => list.filter((r) => r.status === st).length;

  return (
    <Shell roles={["admin"]}>
      <PageTitle title="Enrollments" subtitle="Everyone who paid. Website payments unlock on their own when the student signs in with the same verified email or phone. If only the parent's phone matches, approve it here." />
      {more && <MoreNotice shown={show} href={`/admin/enrollments?show=${show * 2}`} what="payments" />}
      <Card title="Coupons" className="mb-6"><Coupons coupons={coupons ?? []} /></Card>
      <div className="grid gap-6 xl:grid-cols-[1fr_1.6fr]">
        <Card title="Add an enrollment"><AddEnrollment /></Card>

        <Card title={`All enrollments (${list.length})`} action={<span className="text-xs text-muted">{count("claimed")} unlocked · {count("pending")} waiting · {count("revoked")} refunded</span>} pad={false}>
          {list.length === 0 ? (
            <div className="p-5"><Empty icon={UserCheck} title="No enrollments yet" body="When someone pays on the website, they appear here." /></div>
          ) : (
            <ul className="divide-y divide-border border-t border-border">
              {list.map((r) => (
                <li key={r.id} className="flex flex-wrap items-start gap-3 px-5 py-3 text-sm">
                  <div className="min-w-0 flex-1">
                    <PersonLink studentId={r.claimed_by} className="font-medium">{(r.claimed_by && name[r.claimed_by]) || r.student_name || r.email || r.phone}</PersonLink>
                    <div className="truncate text-xs text-muted">
                      {[r.email, r.phone].filter(Boolean).join(" · ")} · {date(r.created_at)} · {r.source === "manual" ? "added by you" : "website"}
                      {r.amount_paise != null && ` · ₹${(r.amount_paise / 100).toLocaleString("en-IN")}`}
                    </div>
                    {r.status === "claimed" && <div className="text-xs text-muted">→ {name[r.claimed_by] ? <Link href={`/admin/analytics/students/${r.claimed_by}`} className="underline">{name[r.claimed_by]}</Link> : "deleted account"} (matched by {how[r.matched_by] ?? "?"})</div>}
                    {r.status === "pending" && r.suggested_student && <div className="text-xs text-warning">Parent phone matches {name[r.suggested_student] ?? "a student"}: needs your approval</div>}
                    <div className="font-mono text-[11px] text-subtle">{r.reference}</div>
                  </div>
                  <div className="flex flex-col items-end gap-2">
                    <Badge tone={tone[r.status]}>{label[r.status]}</Badge>
                    {r.status === "pending" && r.suggested_student && name[r.suggested_student] && <ApproveButton purchaseId={r.id} studentName={name[r.suggested_student]} />}
                    {r.status === "pending" && <AssignForm purchaseId={r.id} students={students ?? []} />}
                    {r.status !== "revoked" && <RevokeButton reference={r.reference} amountPaise={r.amount_paise} />}
                  </div>
                </li>
              ))}
            </ul>
          )}
        </Card>
      </div>
    </Shell>
  );
}

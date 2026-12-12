import PersonLink from "../PersonLink";
import { Clock, IndianRupee, RotateCcw, Unlock, UserCheck } from "lucide-react";
import Shell from "@/components/shell/Shell";
import { Badge, Card, Empty, PageTitle, StatCard } from "@/components/ui";
import { adminPage } from "@/lib/supabase/server";
import { fetchAll } from "@/lib/fetch-all";
import { AddEnrollment, ApproveButton, AssignForm, DeleteEnrollmentButton, FetchDetailsButton, RevokeButton } from "./EnrollmentForms";
import { DownloadCsv, MonthPicker } from "./controls";
import Coupons from "./Coupons";
import MoreNotice from "../MoreNotice";

export const metadata = { title: "Payments · Studio · Beyond Tatva" };

const tone = { claimed: "success", pending: "warning", revoked: "danger" };
const label = { claimed: "Unlocked", pending: "Waiting for sign-in", revoked: "Refunded" };
const how = { email: "email", phone: "login phone", parent_phone: "parent phone", admin: "by you" };
const money = (paise) => `₹${(paise / 100).toLocaleString("en-IN", { maximumFractionDigits: 2 })}`;
const date = (t) => new Date(t).toLocaleString("en-IN", { day: "numeric", month: "short", year: "numeric", hour: "numeric", minute: "2-digit", timeZone: "Asia/Kolkata" });
const METHOD = { upi: "UPI", card: "Card", netbanking: "Net banking", wallet: "Wallet", emi: "EMI" };

// "2026-12" → the IST month as UTC ISO bounds; anything else → no month (all payments).
function monthRange(value) {
  const m = /^(\d{4})-(0[1-9]|1[0-2])$/.exec(value ?? "");
  if (!m) return null;
  const y = Number(m[1]), mo = Number(m[2]);
  return { month: value, start: new Date(Date.UTC(y, mo - 1, 1) - 330 * 60_000).toISOString(), end: new Date(Date.UTC(y, mo, 1) - 330 * 60_000).toISOString() };
}

// Where the money came from, one line: "UPI · name@okaxis · +91 98… · HDFC · ref 1234".
function source(r) {
  const d = r.pay_details;
  if (r.source === "manual") return "Added by you (UPI / cash / school)";
  if (!d) return "Website (Razorpay)";
  return [METHOD[d.method] ?? d.method, d.vpa, d.card_network && `${d.card_network} ••${d.card_last4 ?? ""}`, d.bank, d.wallet,
    d.contact && `payer ${d.contact}`, d.email && d.email !== r.email ? d.email : null, d.bank_ref && `ref ${d.bank_ref}`].filter(Boolean).join(" · ");
}

export default async function PaymentsPage({ searchParams }) {
  const sp = await searchParams;
  const range = monthRange(sp?.month);
  const show = Math.min(Math.max(Number(sp?.show) || 500, 500), 5000);
  const { rows, students, coupons } = await adminPage(async (supabase) => {
    let q = supabase.from("purchases").select("*").order("created_at", { ascending: false }).limit(show + 1);
    if (range) q = q.gte("created_at", range.start).lt("created_at", range.end);
    const [{ data: rows }, { data: students }, { data: coupons }] = await Promise.all([
      q,
      fetchAll((a, b) => supabase.from("profiles").select("id, full_name, guardian_phone").eq("role", "student").order("full_name").order("id").range(a, b)),
      supabase.from("coupons").select("id, code, price_inr, valid_from, valid_until, active").order("created_at", { ascending: false }).limit(20),
    ]);
    return { rows, students, coupons };
  });
  const name = Object.fromEntries((students ?? []).map((s) => [s.id, s.full_name]));
  const more = (rows ?? []).length > show;
  const list = (rows ?? []).slice(0, show);
  const count = (st) => list.filter((r) => r.status === st).length;
  const collected = list.filter((r) => r.status !== "revoked").reduce((n, r) => n + (r.amount_paise ?? 0), 0);
  const missing = list.filter((r) => r.source === "website" && !r.pay_details).length;

  return (
    <Shell roles={["admin"]}>
      <PageTitle title="Payments" subtitle="Who paid, how, and whether the course is unlocked.">
        <MonthPicker month={range?.month} />
      </PageTitle>
      {more && <MoreNotice shown={show} href={`/admin/enrollments?${range ? `month=${range.month}&` : ""}show=${show * 2}`} what="payments" />}
      <div className="mb-6 grid grid-cols-2 gap-3 xl:grid-cols-4">
        <StatCard tone="people" icon={IndianRupee} label="Collected" value={money(collected)} hint={range ? "this month, not refunded" : "not refunded"} />
        <StatCard tone="people" icon={Unlock} label="Unlocked" value={count("claimed")} />
        <StatCard tone="people" icon={Clock} label="Waiting for sign-in" value={count("pending")} />
        <StatCard tone="people" icon={RotateCcw} label="Refunded" value={count("revoked")} />
      </div>
      <div className="grid gap-6 xl:grid-cols-[1fr_1.6fr]">
        <div className="space-y-6">
          <Card title="Add a payment"><AddEnrollment /></Card>
          <Card title="Coupons"><Coupons coupons={coupons ?? []} /></Card>
        </div>

        <Card title={`${range ? "This month" : "All payments"} (${list.length})`} action={<DownloadCsv month={range?.month} rows={list} />} pad={false}>
          {missing > 0 && <div className="flex flex-wrap items-center gap-3 border-t border-border px-5 py-3 text-sm text-muted">{missing} older website payment{missing === 1 ? "" : "s"} without UPI / card details. <FetchDetailsButton /></div>}
          {list.length === 0 ? (
            <div className="p-5"><Empty tone="people" icon={UserCheck} title="No payments yet" body="Website payments appear here on their own. Add UPI, cash or school payments on the left." /></div>
          ) : (
            <ul className="divide-y divide-border border-t border-border">
              {list.map((r) => {
                const who = (r.claimed_by && name[r.claimed_by]) || r.student_name || r.email || r.phone || "Unnamed";
                return (
                  <li key={r.id} className="flex flex-wrap items-start gap-3 px-5 py-3 text-sm">
                    <div className="min-w-0 flex-1">
                      <div className="flex flex-wrap items-center gap-2">
                        <PersonLink studentId={r.claimed_by} className="font-medium">{who}</PersonLink>
                        {r.amount_paise != null && <span className="font-semibold">{money(r.amount_paise)}</span>}
                      </div>
                      <div className="text-xs text-muted">{[r.parent_name && `Parent ${r.parent_name}`, r.phone, r.email, date(r.created_at)].filter(Boolean).join(" · ")}</div>
                      <div className="text-xs">{source(r)}</div>
                      {r.status === "claimed" && <div className="text-xs text-muted">Unlocked for {name[r.claimed_by] ?? "a deleted account"} (matched by {how[r.matched_by] ?? "?"})</div>}
                      {r.status === "pending" && r.suggested_student && <div className="text-xs text-warning">Parent phone matches {name[r.suggested_student] ?? "a student"}: needs your OK</div>}
                      <div className="font-mono text-[11px] text-subtle">{r.reference}</div>
                    </div>
                    <div className="flex flex-col items-end gap-2">
                      <Badge tone={tone[r.status]}>{label[r.status]}</Badge>
                      {r.status === "pending" && r.suggested_student && name[r.suggested_student] && <ApproveButton purchaseId={r.id} studentName={name[r.suggested_student]} />}
                      {r.status === "pending" && <AssignForm purchaseId={r.id} students={students ?? []} />}
                      {r.status !== "revoked" && <RevokeButton reference={r.reference} amountPaise={r.amount_paise} />}
                      <DeleteEnrollmentButton id={r.id} name={who} claimed={r.status === "claimed"} />
                    </div>
                  </li>
                );
              })}
            </ul>
          )}
        </Card>
      </div>
    </Shell>
  );
}

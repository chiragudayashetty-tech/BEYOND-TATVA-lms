import Link from "next/link";
import { School } from "lucide-react";
import Shell from "@/components/shell/Shell";
import { Badge, Card, Empty, PageTitle, StatCard } from "@/components/ui";
import { requireAdmin } from "@/lib/supabase/server";
import { AFTER_STATUSES, OUTREACH_STATUSES, isOpen, normalStatus, statusTone, todayIST } from "@/lib/outreach";
import { leadOutcome } from "@/lib/crm";
import { OutreachForm, OutreachRow } from "./OutreachForms";

export const metadata = { title: "School outreach · Admin · Beyond Tatva" };

const fmt = (d) => new Date(`${d}T00:00:00+05:30`).toLocaleDateString("en-IN", { timeZone: "Asia/Kolkata", day: "numeric", month: "short" });

export default async function OutreachPage({ searchParams }) {
  const { status: filter, after } = await searchParams;
  const { supabase } = await requireAdmin();
  const [{ data, error }, { data: leadRows }] = await Promise.all([
    supabase.from("outreach_schools")
      .select("id, name, area, contact, phone, status, after_status, calls, visits, history, next_step, next_date, notes, updated_at")
      .order("next_date", { ascending: true, nullsFirst: false }).order("name"),
    supabase.from("leads").select("school_name, status, do_not_contact"),
  ]);
  // Lead numbers per school (case-insensitive name match): forms → won, for the card and the Pipeline link.
  const leadStats = new Map();
  for (const l of leadRows ?? []) {
    const k = String(l.school_name ?? "").trim().toLowerCase();
    if (!k) continue;
    const c = leadStats.get(k) ?? { total: 0, won: 0, open: 0 };
    const o = leadOutcome(l.status, false, l.do_not_contact);
    c.total += 1; if (o === "won") c.won += 1; if (o === "open") c.open += 1;
    leadStats.set(k, c);
  }
  const all = data ?? [];
  const today = todayIST();
  const due = all.filter((s) => s.next_date && s.next_date <= today && isOpen(s));
  const won = all.filter((s) => ["Workshop confirmed", "Workshop done"].includes(normalStatus(s.status))).length;
  const st = (s) => normalStatus(s.status) || "Not contacted";
  const counts = Object.fromEntries(OUTREACH_STATUSES.map((x) => [x, all.filter((s) => st(s) === x).length]));
  const byStatus = filter === "due" ? due : filter ? all.filter((s) => st(s) === filter) : all;
  const rows = after ? byStatus.filter((s) => (s.after_status || "") === after) : byStatus;
  const chip = (key, label, n) => (
    <Link key={key} href={key ? `?status=${encodeURIComponent(key)}` : "?"} className={`chip min-h-11 px-4 ${filter === key || (!filter && !key) ? "bg-primary text-primary-fg" : "bg-surface-2"}`}>{label} · {n}</Link>
  );

  return (
    <Shell roles={["admin"]}>
      <PageTitle title="School outreach" subtitle="Every school you approach: who to talk to, calls and visits so far, and the next follow-up. This is the main record: the School Outreach Google Sheet copies it every 5 minutes." />

      <div className="mb-6 grid grid-cols-2 gap-3 lg:grid-cols-4">
        <StatCard label="Schools" value={all.length} />
        <StatCard label="Follow-ups due" value={due.length} tone={due.length ? "warning" : "success"} hint="Today or overdue" />
        <StatCard label="Calls · visits" value={`${all.reduce((n, s) => n + s.calls, 0)} · ${all.reduce((n, s) => n + s.visits, 0)}`} />
        <StatCard label="Workshops / partners" value={won} tone="success" />
      </div>

      <Card title="Add a school" className="mb-6"><OutreachForm statuses={OUTREACH_STATUSES} /></Card>

      <div className="mb-4 flex flex-wrap gap-2 text-sm">
        {chip(null, "All", all.length)}
        {chip("due", "Due", due.length)}
        {OUTREACH_STATUSES.filter((st) => counts[st]).map((st) => chip(st, st, counts[st]))}
      </div>
      <div className="mb-4 flex flex-wrap gap-2 text-sm" aria-label="After-workshop status">
        {AFTER_STATUSES.map((a) => {
          const n = all.filter((s) => s.after_status === a).length;
          return n ? <Link key={a} href={after === a ? "?" : `?after=${encodeURIComponent(a)}`} className={`chip min-h-11 px-4 ${after === a ? "bg-primary text-primary-fg" : "bg-surface-2"}`}>After: {a} · {n}</Link> : null;
        })}
      </div>

      {error && <p role="alert" className="mb-4 text-sm text-danger">{error.message}</p>}
      {rows.length ? (
        <ul className="space-y-3">
          {rows.map((s) => (
            <li key={s.id} className="card p-4">
              <div className="flex flex-wrap items-start gap-3">
                <div className="min-w-0 flex-1">
                  <div className="flex flex-wrap items-center gap-2">
                    <span className="font-semibold">{s.name}</span>
                    <Badge tone={statusTone(s.status)}>{s.status || "Not contacted"}</Badge>
                    {s.after_status && <Badge tone={statusTone(s.after_status)}>After: {s.after_status}</Badge>}
                    {s.next_date && s.next_date <= today && isOpen(s) && <Badge tone="danger">{s.next_date < today ? "Overdue" : "Today"}</Badge>}
                  </div>
                  <div className="mt-1 text-xs text-muted">
                    {[s.area, s.contact, s.phone && <a key="p" href={`tel:${s.phone}`} className="underline">{s.phone}</a>].filter(Boolean).reduce((acc, x, i) => (i ? [...acc, " · ", x] : [x]), [])}
                    {!s.area && !s.contact && !s.phone && "No contact yet"}
                  </div>
                  {(s.next_step || s.next_date) && <p className="mt-2 text-sm"><b>Next:</b> {s.next_step || "Follow up"}{s.next_date && ` · ${fmt(s.next_date)}`}</p>}
                  <p className="mt-1 text-xs text-muted">
                    {s.calls} calls · {s.visits} visits
                    {leadStats.get(s.name.trim().toLowerCase()) && (() => {
                      const c = leadStats.get(s.name.trim().toLowerCase());
                      return <> · <Link className="text-primary underline" href={`/admin/pipeline?school=${encodeURIComponent(s.name)}`}>{c.total} leads, {c.open} open, {c.won} won</Link></>;
                    })()}
                  </p>
                </div>
              </div>
              <OutreachRow school={s} statuses={OUTREACH_STATUSES} />
            </li>
          ))}
        </ul>
      ) : (
        <Empty icon={School} title={all.length ? "No schools here" : "No schools yet"} body={all.length ? "Try another filter." : "Add the first school you plan to approach."} />
      )}
    </Shell>
  );
}

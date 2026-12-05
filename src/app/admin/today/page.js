import { Activity, AlertTriangle, CalendarClock, IndianRupee, LogIn, PlayCircle, School, UserPlus, Users } from "lucide-react";
import PersonLink from "../PersonLink";
import Shell from "@/components/shell/Shell";
import { Badge, Card, Empty, PageTitle, StatCard } from "@/components/ui";
import { COURSE_ID } from "@/lib/catalog";
import { createAdminClient } from "@/lib/supabase/admin";
import { isPreview, requireAdmin } from "@/lib/supabase/server";
import { statusTone } from "@/lib/outreach";
import { addDays, due, staleSheets, groupByTab, isDueNow, istToday, leadsToFollow, schoolsToFollow, shortDate, telLink, waLink } from "@/lib/today";
import ContactActions from "./ContactActions";

export const metadata = { title: "Today · Studio · Beyond Tatva" };
export const dynamic = "force-dynamic";

const DUE = { overdue: ["danger", "Overdue"], today: ["warning", "Today"], soon: ["primary", "Upcoming"] };
function DueBadge({ date, today }) {
  const d = due(date, today);
  if (!DUE[d]) return null;
  return <Badge tone={DUE[d][0]}>{DUE[d][1]} · {shortDate(date)}</Badge>;
}

// Leads come from sheet_snapshot (signed up / Module 0 / paid are computed there). It is service-role only,
// so this page checks the admin role first and never hands the raw snapshot to the browser.
async function loadLeads() {
  if (isPreview) return { leads: [], error: null };
  try {
    const { data, error } = await createAdminClient().rpc("sheet_snapshot", { p_course: COURSE_ID });
    return { leads: data?.leads ?? [], error: error?.message ?? null };
  } catch (e) {
    return { leads: [], error: e.message };
  }
}

export default async function TodayPage({ searchParams }) {
  const pick = String((await searchParams)?.school ?? "").trim();
  const sameSchool = (x) => !pick || String(x ?? "").trim().toLowerCase() === pick.toLowerCase();
  // Leads are read with the service role (sheet_snapshot), so the real admin check (is_admin) comes first.
  const { supabase } = await requireAdmin();
  const today = istToday();
  const weekAgo = `${addDays(today, -7)}T00:00:00+05:30`; // the last 7 days, IST
  const [{ data: schoolRows }, { count: paidWeek }, { leads: leadRows, error: leadError }, { data: health }, { data: act }] = await Promise.all([
    supabase.from("outreach_schools").select("id, name, area, contact, phone, status, after_status, next_step, next_date, history, calls, visits"),
    supabase.from("purchases").select("id", { count: "exact", head: true }).in("status", ["pending", "claimed"]).gte("created_at", weekAgo),
    loadLeads(),
    supabase.from("sheet_sync_health").select("book, last_pull_at"),
    supabase.rpc("admin_today_activity", { p_since: `${today}T00:00:00+05:30` }),
  ]);
  const a = act ?? { signups: 0, sign_ins: 0, active: 0, paid: 0, modules: [], quizzes: [], people: [] };
  // A sheet that hasn't pulled for 30+ minutes has stopped syncing (timers off, key changed, script error).
  const SHEET_NAMES = { sheets: "School Outreach sheet", tracker: "School Leads Tracker" };
  const stale = staleSheets(health);
  const allLeads = leadsToFollow(leadRows, today);
  const schoolNames = [...new Set([...(schoolRows ?? []).map((s) => s.name), ...allLeads.map((l) => l.school)].filter(Boolean))].sort();
  const schools = schoolsToFollow(schoolRows, today).filter((s) => sameSchool(s.name));
  const leads = allLeads.filter((l) => sameSchool(l.school));
  const groups = groupByTab(leads);

  return (
    <Shell roles={["admin"]}>
      <PageTitle title="Today" subtitle="What students did today (IST, test accounts left out), then who to contact." />
      {stale.map((h) => (
        <p key={h.book} role="alert" className="mb-4 flex items-start gap-2 rounded-xl bg-danger-soft p-3 text-sm text-danger">
          <AlertTriangle size={16} className="mt-0.5 shrink-0" />
          <span><b>{SHEET_NAMES[h.book] ?? h.book} stopped syncing</b>{h.last_pull_at ? ` (last sync ${new Date(h.last_pull_at).toLocaleString("en-IN", { timeZone: "Asia/Kolkata", day: "numeric", month: "short", hour: "numeric", minute: "2-digit" })})` : ""}. Open the sheet → Beyond Tatva sync → Check sync. Cell A1 says why.</span>
        </p>
      ))}
      <div className="mb-4 grid grid-cols-2 gap-3 lg:grid-cols-4">
        <StatCard label="New sign-ups" value={a.signups} hint="accounts made today" icon={UserPlus} tone="primary" />
        <StatCard label="Signed in" value={a.sign_ins} hint="logged in today" icon={LogIn} tone="primary" />
        <StatCard label="Active" value={a.active} hint="used the app today" icon={Activity} tone="success" />
        <StatCard label="Paid today" value={a.paid} hint={`${paidWeek ?? 0} in the last 7 days`} icon={IndianRupee} tone="success" />
      </div>
      <div className="mb-6 grid gap-4 lg:grid-cols-2">
        <Card title="Watching, by module">
          {a.modules.length === 0 ? <p className="text-sm text-muted">No one watched yet today.</p> : (
            <ul className="divide-y divide-border text-sm">{a.modules.map((m) => (
              <li key={m.title} className="flex items-center justify-between gap-3 py-2">
                <span className="min-w-0 truncate font-medium"><PlayCircle size={14} className="mr-1 inline text-muted" />{m.title}</span>
                <span className="shrink-0 text-muted">{m.students} student{m.students === 1 ? "" : "s"} · {m.minutes} min · {m.finished} lesson{m.finished === 1 ? "" : "s"} done</span>
              </li>))}</ul>)}
        </Card>
        <Card title="Quizzes">
          {a.quizzes.length === 0 ? <p className="text-sm text-muted">No quiz tries yet today.</p> : (
            <ul className="divide-y divide-border text-sm">{a.quizzes.map((q) => (
              <li key={q.title} className="flex items-center justify-between gap-3 py-2">
                <span className="min-w-0 truncate font-medium">{q.title}</span>
                <span className="shrink-0 text-muted">{q.tries} tr{q.tries === 1 ? "y" : "ies"} · {q.passed} passed · {q.students} student{q.students === 1 ? "" : "s"}</span>
              </li>))}</ul>)}
        </Card>
      </div>
      <Card title={`Students today (${a.people.length})`} className="mb-6">
        {a.people.length === 0 ? <p className="text-sm text-muted">No student activity yet today.</p> : (
          <ul className="divide-y divide-border text-sm">{a.people.map((p) => (
            <li key={p.id} className="py-2">
              <div className="flex flex-wrap items-center justify-between gap-2">
                <span className="font-medium"><PersonLink studentId={p.id}>{p.full_name || "No name"}</PersonLink>{p.grade ? <span className="font-normal text-muted"> · Class {p.grade}</span> : null}</span>
                <span className="flex flex-wrap gap-1.5">
                  {p.new && <Badge tone="primary">New</Badge>}
                  {p.signed_in && <Badge tone="neutral">Signed in</Badge>}
                  {p.finished > 0 && <Badge tone="success">{p.finished} lesson{p.finished === 1 ? "" : "s"} done</Badge>}
                </span>
              </div>
              {(p.watched || p.quizzes) && <p className="mt-0.5 text-xs text-muted">{[p.watched && `Watched: ${p.watched}`, p.quizzes && `Quiz: ${p.quizzes}`].filter(Boolean).join(" · ")}</p>}
            </li>))}</ul>)}
      </Card>

      <form method="get" className="mb-4 flex flex-wrap items-end gap-2" aria-label="Filter by school">
        <label className="min-w-0 flex-1 basis-56"><span className="label">School</span>
          <select name="school" defaultValue={pick} className="input"><option value="">All schools</option>{schoolNames.map((x) => <option key={x}>{x}</option>)}</select>
        </label>
        <button className="btn-primary min-h-11">Show</button>
        {pick && <a href="/admin/today" className="btn-secondary min-h-11">All</a>}
      </form>
      <div className="mb-6 grid grid-cols-2 gap-3">
        <StatCard label="Schools due" value={schools.filter((s) => isDueNow(s, today)).length} hint="today or overdue" icon={School} tone="warning" />
        <StatCard label="Leads due" value={leads.filter((l) => isDueNow(l, today)).length} hint="today or overdue" icon={Users} tone="warning" />
      </div>

      <Card title={`Schools to follow up (${schools.length})`} className="mb-6">
        {schools.length === 0 ? (
          <Empty icon={CalendarClock} title="No schools to follow up" body="Schools show here when their next date is within a week, or they are at Meeting / Date requested / Workshop confirmed. Add and edit schools in School outreach." />
        ) : (
          <ul className="divide-y divide-border">
            {schools.map((s) => (
              <li key={s.id} className="py-4 first:pt-0">
                <div className="flex flex-wrap items-start justify-between gap-2">
                  <div className="min-w-0">
                    <p className="font-semibold">{s.name}</p>
                    <p className="text-sm text-muted">{[s.area, s.contact, s.phone].filter(Boolean).join(" · ") || "No contact yet"}</p>
                  </div>
                  <div className="flex flex-wrap gap-1.5">
                    {s.status && <Badge tone={statusTone(s.status)}>{s.status}</Badge>}
                    <DueBadge date={s.next_date} today={today} />
                  </div>
                </div>
                {s.next_step && <p className="mt-2 text-sm"><span className="text-muted">Next:</span> {s.next_step}</p>}
                <p className="mt-1 text-xs text-muted">{s.calls} call{s.calls === 1 ? "" : "s"} · {s.visits} visit{s.visits === 1 ? "" : "s"}</p>
                {s.history && (
                  <details className="mt-2 text-sm">
                    <summary className="cursor-pointer text-muted">History</summary>
                    <p className="mt-1 whitespace-pre-wrap break-words">{s.history}</p>
                  </details>
                )}
                <ContactActions kind="school" id={s.id} status={s.status} today={today} tel={telLink(s.phone)} wa={waLink(s.phone, { name: s.contact })} />
              </li>
            ))}
          </ul>
        )}
      </Card>

      <details className="card p-4">
        <summary className="flex min-h-11 cursor-pointer items-center font-semibold">Leads to follow up ({leads.length}) <span className="ml-2 text-sm font-normal text-muted">tap to open</span></summary>
        <div className="mt-4">
        {leadError && (
          <p role="alert" className="mb-4 flex items-center gap-2 rounded-xl bg-danger-soft p-3 text-sm text-danger"><AlertTriangle size={16} /> Leads could not be loaded right now. Try again in a minute.</p>
        )}
        {!leadError && leads.length === 0 ? (
          <Empty icon={Users} title="No leads to follow up" body="Leads show here when they are not paid, not marked do-not-contact, and due within a week or still open." />
        ) : (
          <div className="space-y-6">
            {groups.map(([tab, rows]) => (
              <section key={tab}>
                <h3 className="mb-2 text-sm font-semibold text-muted">{tab} · {rows.length}</h3>
                <ul className="divide-y divide-border">
                  {rows.map((l) => (
                    <li key={l.id} className="py-4 first:pt-0">
                      <div className="flex flex-wrap items-start justify-between gap-2">
                        <div className="min-w-0">
                          <p className="font-semibold"><PersonLink leadId={l.id}>{l.student || "No name"}</PersonLink>{l.grade ? <span className="font-normal text-muted"> · Class {l.grade}</span> : null}</p>
                          <p className="text-sm text-muted">{[l.school, l.phone && `+91 ${l.phone}`].filter(Boolean).join(" · ")}</p>
                        </div>
                        <div className="flex flex-wrap gap-1.5">
                          {l.status && <Badge tone="primary">{l.status}</Badge>}
                          <Badge tone={l.signed_up ? "success" : "neutral"}>{l.signed_up ? "Signed up" : "Not signed up"}</Badge>
                          {l.signed_up && <Badge tone={l.module0 ? "success" : "neutral"}>{l.module0 ? "Module 0 done" : "Module 0 not yet"}</Badge>}
                          <DueBadge date={l.next_date} today={today} />
                        </div>
                      </div>
                      {l.next_step && <p className="mt-2 text-sm"><span className="text-muted">Next:</span> {l.next_step}</p>}
                      <ContactActions kind="lead" id={l.id} status={l.status} today={today} tel={telLink(l.phone)} wa={waLink(l.phone, { student: l.student })} />
                    </li>
                  ))}
                </ul>
              </section>
            ))}
          </div>
        )}
        </div>
      </details>
    </Shell>
  );
}

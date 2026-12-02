import Link from "next/link";
import { ChartLine } from "lucide-react";
import Shell from "@/components/shell/Shell";
import { StudioLink } from "@/components/shell/NavLinks";
import { Badge, Card, Empty, PageTitle, StatCard } from "@/components/ui";
import { adminPage } from "@/lib/supabase/server";
import { fetchAll } from "@/lib/fetch-all";
import { MODULE_STATUS, comingSoon, funnelStages, nudgeList, pct } from "@/lib/analytics";
import PersonLink from "../PersonLink";
import { COURSE_ID } from "@/lib/catalog";
import { FunnelCard } from "./AnalyticsCharts";
import AnalyticsNav, { RangePills } from "./AnalyticsNav";

export const metadata = { title: "Analytics · Studio · Beyond Tatva" };

const money = (paise) => `₹${(paise / 100).toLocaleString("en-IN", { maximumFractionDigits: 0 })}`;
const nowIst = () => new Date(Date.now() + 330 * 60_000);
const utcBoundaryForIstDate = (date) => new Date(date.getTime() - 330 * 60_000).toISOString();
const shortDay = (d) => new Date(d).toLocaleDateString("en-IN", { day: "numeric", month: "short", timeZone: "Asia/Kolkata" });

// Every number is counted in the database (admin_funnel, admin_module_overview, admin_student_scores,
// admin_school_scores): the page no longer loads every progress row, quiz try and PDF view.
export default async function AnalyticsPage({ searchParams }) {
  const params = await searchParams;
  const days = [7, 30, 90].includes(Number(params?.days)) ? Number(params.days) : 30;
  const schoolId = typeof params?.school === "string" ? params.school : "";
  const pickSchool = schoolId && schoolId !== "none" ? schoolId : null;
  const today = nowIst();
  const from = new Date(Date.UTC(today.getUTCFullYear(), today.getUTCMonth(), today.getUTCDate() - days + 1));
  const startAt = utcBoundaryForIstDate(from);
  const endAt = utcBoundaryForIstDate(new Date(Date.UTC(today.getUTCFullYear(), today.getUTCMonth(), today.getUTCDate() + 1)));

  const data = await adminPage(async (supabase) => {
    const [scores, schoolScores, schoolList, funnel, overview, purchases] = await Promise.all([
      supabase.rpc("admin_student_scores", { p_school_id: pickSchool, p_days: days }),
      supabase.rpc("admin_school_scores", { p_days: days }),
      supabase.rpc("admin_schools"),
      supabase.rpc("admin_funnel", { p_course: COURSE_ID, p_from: startAt, p_to: endAt, p_school: pickSchool, p_no_school: schoolId === "none" }),
      supabase.rpc("admin_module_overview", { p_course: COURSE_ID, p_stop_days: 7 }),
      fetchAll((a, b) => supabase.from("purchases").select("amount_paise, status").gte("created_at", startAt).lt("created_at", endAt).order("id").range(a, b)),
    ]);
    return { scores, schoolScores, schoolList, funnel, overview, purchases };
  });
  const failed = ["scores", "schoolScores", "funnel", "overview", "purchases"].some((k) => data[k].error);
  const students = (data.scores.data ?? []).filter((s) => schoolId !== "none" || !s.school_id);
  const counts = data.funnel.data ?? {};
  const modules = data.overview.data?.modules ?? [];
  const current = data.overview.data?.current ?? {};
  const nudge = nudgeList(students);
  const revenue = (data.purchases.data ?? []).filter((row) => row.status !== "revoked").reduce((sum, row) => sum + (row.amount_paise ?? 0), 0);
  const schoolScores = data.schoolScores.data ?? [];

  return <Shell roles={["admin"]}>
    <PageTitle title="Student analytics" subtitle="Who signed up, how far each module got, and who needs a nudge. Test and duplicate accounts are left out.">
      <RangePills value={days} options={[7, 30, 90]} href={(d) => `/admin/analytics?days=${d}${schoolId ? `&school=${schoolId}` : ""}`} />
    </PageTitle>
    <AnalyticsNav active="overview" days={days} />
    <form className="mb-5 flex flex-wrap items-end gap-2" action="/admin/analytics">
      <input type="hidden" name="days" value={days} />
      <label className="w-full sm:w-auto"><span className="label">School</span>
        <select className="input sm:w-72" name="school" defaultValue={schoolId}>
          <option value="">All schools</option><option value="none">No school</option>
          {(data.schoolList.data ?? []).map((school) => <option key={school.id} value={school.id}>{school.name}</option>)}
        </select>
      </label>
      <button className="btn-secondary" type="submit">Apply</button>
      {schoolId && <Link className="btn-ghost" href={`/admin/analytics?days=${days}`}>Clear</Link>}
    </form>
    {failed && <p role="alert" className="mb-4 rounded-xl bg-warning-soft p-3 text-sm text-warning">Some numbers could not load. Refresh the page; what is shown may be incomplete.</p>}

    <div className="mb-5 grid grid-cols-2 gap-3 xl:grid-cols-3">
      <StatCard label="Sign-ups" value={counts.signed_up ?? 0} hint={`In the last ${days} days`} icon={ChartLine} />
      <StatCard label="Bought" value={counts.bought ?? 0} hint={`${pct(counts.bought ?? 0, counts.signed_up ?? 0) ?? 0}% of these sign-ups`} />
      <StatCard label="Revenue recorded" value={money(revenue)} hint={`Payments in the last ${days} days, refunds left out`} />
    </div>

    <div className="grid gap-5 xl:grid-cols-2 [&>*]:min-w-0">
      <FunnelCard stages={funnelStages(counts)} />
      <Card title="Modules" action={<StudioLink href="/admin/analytics/modules" className="inline-flex min-h-11 items-center text-sm font-medium text-primary hover:underline">Names and details</StudioLink>}>
        {modules.length ? <ul className="divide-y divide-border">{modules.map((m) => (
          <li key={m.id}>
            <StudioLink href={`/admin/analytics/modules/${m.id}`} className="-mx-2 block rounded-xl px-2 py-3 transition hover:bg-surface-2">
              <div className="flex flex-wrap items-baseline justify-between gap-x-3 gap-y-1">
                <span className="font-medium">Module {m.position} · {m.title}</span>
                <span className="text-xs text-muted">{comingSoon(m) ? "Coming soon" : `${m.eligible} can open it`}</span>
              </div>
              {m.eligible > 0 && <>
                <div className="mt-2 flex h-2 overflow-hidden rounded-full bg-surface-2" aria-hidden>
                  {["finished", "watching", "stopped"].map((k) => m[k] > 0 && <div key={k} className={MODULE_STATUS[k].bar} style={{ width: `${(m[k] / m.eligible) * 100}%` }} />)}
                </div>
                <p className="mt-1.5 text-xs text-muted">{m.started} started ({pct(m.started, m.eligible)}%) · {m.finished} finished ({pct(m.finished, m.eligible)}%) · <span className={m.stopped ? "font-medium text-danger" : ""}>{m.stopped} stopped</span> · {m.not_started} not started</p>
              </>}
            </StudioLink>
          </li>))}</ul> : <Empty title="No modules yet" body="Add modules in Content." />}
      </Card>
    </div>

    <Card title={`Needs a nudge (${nudge.length})`} className="mt-5" action={<span className="text-xs text-muted">No learning for 7+ days</span>} pad={false}>
      {nudge.length ? <div className="overflow-x-auto"><table className="w-full min-w-[640px] text-left text-sm">
        <thead className="bg-surface-2 text-xs text-muted"><tr><th className="px-4 py-3">Student</th><th className="px-4 py-3">School</th><th className="px-4 py-3">Now on</th><th className="px-4 py-3">Last learned</th><th className="px-4 py-3">Why</th></tr></thead>
        <tbody className="divide-y divide-border">{nudge.slice(0, 50).map((n) => {
          const [position, onPct] = current[n.student_id] ?? [];
          return <tr key={n.student_id}>
            <td className="px-4 py-3"><PersonLink studentId={n.student_id} className="font-medium">{n.full_name || "Student"}</PersonLink> {n.paid && <Badge tone="success">Paid</Badge>}</td>
            <td className="px-4 py-3 text-muted">{n.school ?? "–"}</td>
            <td className="px-4 py-3 tabular-nums">{position == null ? "–" : `Module ${position} · ${onPct ?? 0}%`}</td>
            <td className="px-4 py-3 text-muted">{n.last ? shortDay(n.last) : "Never"}</td>
            <td className="px-4 py-3"><Badge tone={n.reason === "Never started" ? "warning" : "danger"}>{n.reason}</Badge></td>
          </tr>;
        })}</tbody></table>
        {nudge.length > 50 && <p className="border-t border-border px-4 py-3 text-xs text-muted">Showing the 50 who have been quiet longest. Students → &quot;Inactive 14+ days&quot; lists everyone.</p>}
      </div> : <div className="p-5"><Empty title="Nobody needs a nudge" body="Every student has learned in the last 7 days or finished the course." /></div>}
    </Card>

    <Card title="Schools at a glance" className="mt-5" pad={false} action={<StudioLink href={`/admin/analytics/schools?days=${days}`} className="inline-flex min-h-11 items-center text-sm font-medium text-primary hover:underline">All schools</StudioLink>}>
      {schoolScores.length ? <div className="overflow-x-auto"><table className="w-full min-w-[560px] text-left text-sm">
        <thead className="bg-surface-2 text-xs text-muted"><tr><th className="px-4 py-3">School</th><th className="px-4 py-3">Students</th><th className="px-4 py-3">Paid</th><th className="px-4 py-3">Finished M0</th><th className="px-4 py-3">Avg score</th></tr></thead>
        <tbody className="divide-y divide-border">{schoolScores.slice(0, 8).map((school) => <tr key={school.school_id ?? "none"}>
          <td className="px-4 py-3">{school.school}</td><td className="px-4 py-3">{school.students}</td><td className="px-4 py-3">{school.paid}</td><td className="px-4 py-3">{school.finished_module0}</td>
          <td className="px-4 py-3">{school.avg_score == null ? <span title="Not enough student activity to calculate">–</span> : <Badge tone={school.avg_score >= 70 ? "success" : school.avg_score >= 40 ? "warning" : "danger"}>{school.avg_score}</Badge>}</td>
        </tr>)}</tbody></table></div> : <div className="p-5"><Empty title="No school data yet" body="School comparisons will appear here." /></div>}
    </Card>
  </Shell>;
}

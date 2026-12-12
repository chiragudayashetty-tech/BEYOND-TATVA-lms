import { Flag } from "lucide-react";
import Shell from "@/components/shell/Shell";
import { Badge, Card, Empty, SectionDot, PageTitle } from "@/components/ui";
import { adminPage } from "@/lib/supabase/server";
import { getStudioCourse } from "@/lib/data";
import { batchCalendar } from "@/lib/batch-calendar";
import { EndRaceButton, LiveRefresh, SchoolBatchRow, SchoolModuleWeek, SchoolSignupRow, StartRaceForm } from "./RaceForms";

export const metadata = { title: "Class races · Admin · Beyond Tatva" };

const when = (d) => new Date(d).toLocaleString("en-IN", { weekday: "short", day: "numeric", month: "short", hour: "numeric", minute: "2-digit", timeZone: "Asia/Kolkata" });
function RaceTimeLeft({ start, end, now }) {
  const duration = Date.parse(end) - Date.parse(start);
  if (!(duration > 0)) return null;
  const percent = Math.max(0, Math.min(100, Math.round(100 * (Date.parse(end) - now) / duration)));
  return <progress aria-label="Race time remaining" value={percent} max={100} className="h-1 w-full appearance-none overflow-hidden rounded-full bg-surface-2 text-people [&::-moz-progress-bar]:bg-people [&::-webkit-progress-bar]:bg-surface-2 [&::-webkit-progress-value]:bg-people" />;
}

const TONE = { live: "success", upcoming: "primary", ended: "neutral" };
const LABEL = { live: "Live", upcoming: "Upcoming", ended: "Ended (result shown 3 days)" };

export default async function RacesPage() {
  const { races, error, results, schools, batches, course } = await adminPage(async (supabase) => {
    const [{ data: races, error }, { data: results }, { data: schools }, { data: batches }, course] = await Promise.all([supabase.rpc("admin_races"), supabase.rpc("admin_race_results"), supabase.rpc("admin_schools"), supabase.rpc("admin_school_batches"), getStudioCourse()]);
    return { races, error, results, schools, batches, course };
  });
  const now = new Date().getTime();
  const bySchool = Object.groupBy(results ?? [], (x) => x.school_id);
  const paid = (course?.modules ?? []).filter((m) => m.week).sort((a, b) => a.week - b.week);
  const calendar = batchCalendar(course?.modules ?? [], course?.batch1Start, batches);
  const day = (d) => new Date(d).toLocaleDateString("en-IN", { weekday: "short", day: "numeric", month: "short", timeZone: "Asia/Kolkata" });
  return (
    <Shell roles={["admin"]}>
      {races?.some((r) => r.status === "live") && <LiveRefresh />}
      <PageTitle title="Races and batches" subtitle="After a workshop: set the school&apos;s batch start and start a class race. Its students see which class leads on Module 0 watched and on enrolments." />
      <Card title={<><SectionDot tone="people" />{`Running batches (${calendar.length})`}</>} className="mb-6" pad={false}
        action={<span className="text-xs text-muted">Red = a module with no lessons opens within 7 days or is already open</span>}>
        {calendar.length ? (
          <div className="divide-y divide-border">
            {calendar.map((b) => (
              <div key={b.name} className="px-5 py-4">
                <p className="font-medium">{b.name} {b.alert && <Badge tone="danger">Empty module due</Badge>}</p>
                <p className="text-sm text-muted">Started {day(b.start)}{b.students != null && ` · ${b.students} students`}{b.next ? ` · next: ${b.next.title} on ${day(b.next.at)}` : " · all modules open"}</p>
                <ul className="mt-2 flex flex-wrap gap-2 text-xs">
                  {b.modules.map((m) => (
                    <li key={m.id} className={`rounded-full border px-2 py-1 ${m.empty && (m.open || m.soon) ? "border-danger text-danger" : m.open ? "border-border text-muted" : "border-border"}`}>
                      {day(m.at)} · {m.title}{m.empty ? " (no lessons)" : ""}
                    </li>
                  ))}
                </ul>
              </div>
            ))}
          </div>
        ) : <div className="p-5"><Empty tone="people" title="No batches running" body="Set a school's batch start below." /></div>}
      </Card>
      <div className="grid gap-6 xl:grid-cols-[1fr_1.2fr]">
        <Card title={<><SectionDot tone="people" />Start a race</>}><StartRaceForm schools={schools ?? []} /></Card>
        <Card title={<><SectionDot tone="people" />Races</>} pad={false}>
          {error && <p role="alert" className="m-5 text-sm text-danger">Races could not load. Try again.</p>}
          {races?.length ? (
            <ul className="divide-y divide-border">
              {races.map((r) => (
                <li key={r.school_id} className="flex flex-wrap items-center justify-between gap-3 px-5 py-4">
                  <div>
                    <p className="font-medium">{r.school} <Badge tone={TONE[r.status]}>{LABEL[r.status]}</Badge></p>
                    <p className="text-sm text-muted">{when(r.starts_at)} → {when(r.ends_at)} · {r.grades?.length ? `Class ${r.grades.join(", ")}` : "All classes"}</p>
                  </div>
                  <EndRaceButton schoolId={r.school_id} live={r.status === "live"} />
                  {r.status === "live" && <RaceTimeLeft start={r.starts_at} end={r.ends_at} now={now} />}
                  <RaceResults rows={bySchool[r.school_id]} live={r.status === "live"} />
                </li>
              ))}
            </ul>
          ) : !error && <div className="p-5"><Empty tone="people" icon={Flag} title="No races yet" body="Start one for the school you just ran a workshop at." /></div>}
        </Card>
      </div>
      <Card title={<><SectionDot tone="people" />School batches</>} className="mt-6" pad={false}
        action={<span className="text-xs text-muted">Module 1 opens at this time (IST), then one module every week</span>}>
        <p className="px-5 pt-4 text-sm text-muted">One school = one batch. Every student of the school gets the same dates, however late they join. Clear the date to go back to weekly batches by join date.</p>
        {batches?.length ? <div className="divide-y divide-border">{batches.map((s) => (
          <div key={s.id}>
            <SchoolBatchRow school={s} />
            {s.batch_start && paid.length > 0 && (
              <details className="px-5 pb-4">
                <summary className="min-h-11 cursor-pointer py-2 text-sm font-medium text-primary">Shuffle modules for {s.name}</summary>
                <p className="mb-1 text-xs text-muted">Week 1 opens on the batch start, week 2 seven days later, and so on. Only this school changes.</p>
                <div className="divide-y divide-border">{paid.map((m) => <SchoolModuleWeek key={m.id} schoolId={s.id} module={m} week={s.module_weeks?.[m.id]} />)}</div>
              </details>
            )}
          </div>
        ))}</div>
          : <div className="p-5"><Empty tone="people" title="No schools yet" body="Add a school in Schools and people." /></div>}
      </Card>
      <Card title={<><SectionDot tone="people" />Sign-up school list</>} className="mt-6" pad={false}
        action={<span className="text-xs text-muted">Place 1 = top. Empty = A–Z after the placed ones. Same order on the website chat.</span>}>
        {batches?.length ? <div className="divide-y divide-border">{[...batches].sort((a, b) => (a.signup_order ?? 1e9) - (b.signup_order ?? 1e9) || a.name.localeCompare(b.name)).map((s) => <SchoolSignupRow key={s.id} school={s} />)}</div>
          : <div className="p-5"><Empty tone="people" title="No schools yet" body="Add a school in Schools and people." /></div>}
      </Card>
    </Shell>
  );
}

function RaceResults({ rows, live }) {
  if (!rows?.length) return <p className="w-full text-sm text-muted">No students from the race classes yet.</p>;
  const top = (k) => Math.max(...rows.map((x) => Number(x[k])));
  const [w, e] = [top("watched"), top("enrolled")];
  return (
    <div className="w-full overflow-x-auto">
      <table className="w-full text-sm">
        <caption className="pb-1 text-left text-xs text-muted">{live ? "Live results · updates every 30 s" : "Results"} · Module 0 watched and enrolled during the race</caption>
        <thead><tr className="text-left text-xs text-muted"><th className="py-1 pr-3 font-medium">Class</th><th className="py-1 pr-3 font-medium">Students</th><th className="py-1 pr-3 font-medium">Watched M0</th><th className="py-1 font-medium">Enrolled</th></tr></thead>
        <tbody>{rows.map((x) => (
          <tr key={x.class} className="border-t border-border">
            <td className="py-1.5 pr-3 font-medium">{x.class}</td>
            <td className="py-1.5 pr-3">{x.students}</td>
            <td className={`py-1.5 pr-3 ${w > 0 && Number(x.watched) === w ? "font-semibold text-success" : ""}`}>{x.watched}</td>
            <td className={`py-1.5 ${e > 0 && Number(x.enrolled) === e ? "font-semibold text-success" : ""}`}>{x.enrolled}</td>
          </tr>
        ))}</tbody>
      </table>
    </div>
  );
}

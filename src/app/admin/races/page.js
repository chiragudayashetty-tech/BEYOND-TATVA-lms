import { Flag } from "lucide-react";
import Shell from "@/components/shell/Shell";
import { Badge, Card, Empty, PageTitle } from "@/components/ui";
import { adminPage } from "@/lib/supabase/server";
import { getStudioCourse } from "@/lib/data";
import { batchCalendar } from "@/lib/batch-calendar";
import { EndRaceButton, SchoolBatchRow, StartRaceForm } from "./RaceForms";

export const metadata = { title: "Class races · Admin · Beyond Tatva" };

const when = (d) => new Date(d).toLocaleString("en-IN", { weekday: "short", day: "numeric", month: "short", hour: "numeric", minute: "2-digit", timeZone: "Asia/Kolkata" });
const TONE = { live: "success", upcoming: "primary", ended: "neutral" };
const LABEL = { live: "Live", upcoming: "Upcoming", ended: "Ended (result shown 3 days)" };

export default async function RacesPage() {
  const { races, error, schools, batches, course } = await adminPage(async (supabase) => {
    const [{ data: races, error }, { data: schools }, { data: batches }, course] = await Promise.all([supabase.rpc("admin_races"), supabase.rpc("admin_schools"), supabase.rpc("admin_school_batches"), getStudioCourse()]);
    return { races, error, schools, batches, course };
  });
  const calendar = batchCalendar(course?.modules ?? [], course?.batch1Start, batches);
  const day = (d) => new Date(d).toLocaleDateString("en-IN", { weekday: "short", day: "numeric", month: "short", timeZone: "Asia/Kolkata" });
  return (
    <Shell roles={["admin"]}>
      <PageTitle title="Races and batches" subtitle="After a workshop: set the school&apos;s batch start and start a class race. Its students see which class leads on Module 0 watched and on enrolments." />
      <Card title={`Running batches (${calendar.length})`} className="mb-6" pad={false}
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
        ) : <div className="p-5"><Empty title="No batches running" body="Set a school's batch start below." /></div>}
      </Card>
      <div className="grid gap-6 xl:grid-cols-[1fr_1.2fr]">
        <Card title="Start a race"><StartRaceForm schools={schools ?? []} /></Card>
        <Card title="Races" pad={false}>
          {error && <p role="alert" className="m-5 text-sm text-danger">Races could not load. Try again.</p>}
          {races?.length ? (
            <ul className="divide-y divide-border">
              {races.map((r) => (
                <li key={r.school_id} className="flex flex-wrap items-center justify-between gap-3 px-5 py-4">
                  <div>
                    <p className="font-medium">{r.school} <Badge tone={TONE[r.status]}>{LABEL[r.status]}</Badge></p>
                    <p className="text-sm text-muted">{when(r.starts_at)} → {when(r.ends_at)}</p>
                  </div>
                  <EndRaceButton schoolId={r.school_id} live={r.status === "live"} />
                </li>
              ))}
            </ul>
          ) : !error && <div className="p-5"><Empty icon={Flag} title="No races yet" body="Start one for the school you just ran a workshop at." /></div>}
        </Card>
      </div>
      <Card title="School batches" className="mt-6" pad={false}
        action={<span className="text-xs text-muted">Module 1 opens at this time (IST), then one module every week</span>}>
        <p className="px-5 pt-4 text-sm text-muted">One school = one batch. Every student of the school gets the same dates, however late they join. Clear the date to go back to weekly batches by join date.</p>
        {batches?.length ? <div className="divide-y divide-border">{batches.map((s) => <SchoolBatchRow key={s.id} school={s} />)}</div>
          : <div className="p-5"><Empty title="No schools yet" body="Add a school in Schools and people." /></div>}
      </Card>
    </Shell>
  );
}

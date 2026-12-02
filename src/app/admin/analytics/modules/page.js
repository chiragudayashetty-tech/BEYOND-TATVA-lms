import { ChartLine } from "lucide-react";
import Shell from "@/components/shell/Shell";
import { StudioLink } from "@/components/shell/NavLinks";
import { Badge, Empty, PageTitle } from "@/components/ui";
import { COURSE_ID } from "@/lib/catalog";
import { STOP_DAYS, comingSoon, pct, stopDays } from "@/lib/analytics";
import { adminPage } from "@/lib/supabase/server";
import AnalyticsNav, { RangePills } from "../AnalyticsNav";
import { Share, StatusBar } from "../ModuleBits";

export const metadata = { title: "Modules · Analytics · Beyond Tatva" };

// Studio → Analytics → Modules: every module in one database call (admin_module_overview).
export default async function ModulesPage({ searchParams }) {
  const stop = stopDays((await searchParams)?.stop);
  const { overview, error } = await adminPage(async (supabase) => {
    const { data, error } = await supabase.rpc("admin_module_overview", { p_course: COURSE_ID, p_stop_days: stop });
    return { overview: data, error };
  });
  const modules = overview?.modules ?? [];

  return (
    <Shell roles={["admin"]}>
      <PageTitle title="Modules" subtitle="Who can open each module, who started, finished or stopped, and how its quiz, assignment and PDFs went. Real students only: test and duplicate accounts are left out.">
        <RangePills value={stop} options={STOP_DAYS} href={(d) => `/admin/analytics/modules?stop=${d}`} label="Counts as stopped after" suffix=" days" />
      </PageTitle>
      <AnalyticsNav active="modules" />
      <p className="mb-4 text-sm text-muted"><strong className="font-semibold text-fg">Stopped</strong> = started, not finished, and nothing done in that module (watching, quiz, hand-in, PDF) for {stop} days. <strong className="font-semibold text-fg">Started</strong> = really played part of a lesson.</p>
      {error && <p role="alert" className="mb-4 rounded-xl bg-danger-soft p-3 text-sm text-danger">Module numbers could not load. Refresh the page.</p>}
      {modules.length ? (
        <div className="grid gap-4 lg:grid-cols-2">{modules.map((m) => <ModuleCard key={m.id} m={m} stop={stop} />)}</div>
      ) : !error && <Empty icon={ChartLine} title="No modules yet" body="Add modules in Content." />}
    </Shell>
  );
}

function ModuleCard({ m, stop }) {
  const soon = comingSoon(m);
  const extras = [
    m.quizzes > 0 && <Share key="q" label="Took the quiz" n={m.quiz_tried} of={m.eligible} hint={`${m.quiz_passed} passed · average ${m.quiz_avg_pct ?? "–"}%`} />,
    m.assignments > 0 && <Share key="a" label="Handed in" n={m.handed_in} of={m.eligible} hint={`${m.marked} marked`} />,
    m.pdfs > 0 && <Share key="p" label="Opened a PDF" n={m.pdf_students} of={m.eligible} hint={`${m.pdf_opens} opens in all`} />,
  ].filter(Boolean);
  return (
    <section className="card flex flex-col p-5">
      <div className="flex items-start gap-3">
        <span className="grid h-10 w-10 shrink-0 place-items-center rounded-xl bg-primary-soft font-semibold text-primary">{m.position}</span>
        <div className="min-w-0 flex-1">
          <h2 className="font-semibold leading-snug">Module {m.position} · {m.title}</h2>
          <p className="text-xs text-muted">{m.lessons} lesson{m.lessons === 1 ? "" : "s"} · {m.eligible} student{m.eligible === 1 ? "" : "s"} can open it</p>
        </div>
        {soon ? <Badge>Coming soon</Badge> : m.is_free ? <Badge tone="success">Free</Badge> : null}
      </div>
      {m.eligible > 0 ? (
        <>
          <div className="mt-4"><StatusBar counts={m} total={m.eligible} /></div>
          <p className="mt-3 rounded-xl bg-surface-2 px-3 py-2 text-sm">
            <strong>{m.started}</strong> started ({pct(m.started, m.eligible) ?? 0}%)
            {m.started > 0 && <> · {pct(m.finished, m.started) ?? 0}% of them finished · {m.avg_pct ?? 0}% watched on average</>}
          </p>
          {extras.length > 0 && <div className="mt-4 grid gap-3 sm:grid-cols-3">{extras}</div>}
        </>
      ) : (
        <p className="mt-4 text-sm text-muted">{soon ? "Nobody can open it yet: it is Coming soon." : "No student can open it yet (not released for their batch, or nobody has the course)."}</p>
      )}
      <StudioLink href={`/admin/analytics/modules/${m.id}?stop=${stop}`} className="btn-secondary mt-4 w-full">See every student</StudioLink>
    </section>
  );
}

import { notFound } from "next/navigation";
import { ArrowLeft, ExternalLink } from "lucide-react";
import Shell from "@/components/shell/Shell";
import { StudioLink } from "@/components/shell/NavLinks";
import { Badge, Card, Empty, PageTitle, StatCard } from "@/components/ui";
import { STOP_DAYS, comingSoon, curvePct, moduleName, pct, stopDays } from "@/lib/analytics";
import { adminPage } from "@/lib/supabase/server";
import AnalyticsNav, { RangePills } from "../../AnalyticsNav";
import { DropOff, Share, StatusBar } from "../../ModuleBits";
import ModuleStudents from "./ModuleStudents";

export const metadata = { title: "Module · Analytics · Beyond Tatva" };

const day = (iso) => (iso ? new Date(iso).toLocaleDateString("en-IN", { day: "numeric", month: "short", timeZone: "Asia/Kolkata" }) : "–");
const byName = (a, b) => String(a.name).localeCompare(String(b.name));

// Names under a summary line, folded away so long lists don't push the page down.
function Names({ label, people, render }) {
  if (!people.length) return null;
  return (
    <details className="group mt-2 rounded-xl border border-border">
      <summary className="flex min-h-11 cursor-pointer list-none items-center justify-between gap-2 px-3 text-sm font-medium [&::-webkit-details-marker]:hidden">
        <span>{label} ({people.length})</span>
        <span className="text-xs text-primary group-open:hidden">Show names</span><span className="hidden text-xs text-primary group-open:inline">Hide</span>
      </summary>
      <ul className="max-h-72 divide-y divide-border overflow-y-auto border-t border-border">
        {people.map((s) => (
          <li key={s.id} className="flex flex-wrap items-center justify-between gap-x-3 gap-y-0.5 px-3 py-2 text-sm">
            <StudioLink href={`/admin/analytics/students/${s.id}`} className="font-medium hover:text-primary hover:underline">{s.name || "Student"}</StudioLink>
            {render && <span className="text-xs text-muted">{render(s)}</span>}
          </li>
        ))}
      </ul>
    </details>
  );
}

// Studio → Analytics → Modules → one module (admin_module_report: one database call).
export default async function ModuleReportPage({ params, searchParams }) {
  const { id } = await params;
  if (!/^[0-9a-f-]{36}$/i.test(id)) notFound();
  const sp = await searchParams;
  const stop = stopDays(sp?.stop);
  const { report, error } = await adminPage(async (supabase) => {
    const { data, error } = await supabase.rpc("admin_module_report", { p_chapter: id, p_stop_days: stop });
    return { report: data, error };
  });
  if (!error && !report) notFound();
  if (error) {
    return <Shell roles={["admin"]}><AnalyticsNav active="modules" /><Empty title="This module could not load" body="Refresh the page in a moment." /></Shell>;
  }

  const m = report.module;
  const students = report.students ?? [];
  const eligible = students.length;
  const count = (k) => students.filter((s) => s.status === k).length;
  const counts = { finished: count("finished"), watching: count("watching"), stopped: count("stopped"), not_started: count("not_started") };
  const started = eligible - counts.not_started;
  const quizzes = (report.quizzes ?? []).filter((q) => q.published);
  const tried = students.filter((s) => s.quiz?.tries > 0);
  const passed = tried.filter((s) => s.quiz.passed);
  const quizAvg = tried.length ? Math.round(tried.reduce((n, s) => n + (s.quiz.avg ?? 0), 0) / tried.length) : null;

  return (
    <Shell roles={["admin"]}>
      <StudioLink href={`/admin/analytics/modules?stop=${stop}`} className="btn-ghost -ml-3 mb-2"><ArrowLeft className="h-4 w-4" /> All modules</StudioLink>
      <PageTitle title={moduleName(m)} subtitle={`${m.is_free ? "Free module" : "Paid module"}${comingSoon(m) ? " · Coming soon" : ""} · ${(report.lessons ?? []).length} lessons. Real students only; test and duplicate accounts are left out.`}>
        <RangePills value={stop} options={STOP_DAYS} href={(d) => `/admin/analytics/modules/${id}?stop=${d}`} label="Counts as stopped after" suffix=" days" />
      </PageTitle>
      <AnalyticsNav active="modules" />

      <div className="grid grid-cols-2 gap-3 sm:gap-4 xl:grid-cols-5">
        <StatCard label="Can open it" value={eligible} hint="Students this module is open for" />
        <StatCard label="Started" value={started} hint={`${pct(started, eligible) ?? 0}% of those who can`} />
        <StatCard label="Finished" value={counts.finished} hint={`${pct(counts.finished, eligible) ?? 0}% · ${pct(counts.finished, started) ?? 0}% of starters`} />
        <StatCard label="Stopped" value={counts.stopped} hint={`${pct(counts.stopped, started) ?? 0}% of starters · ${stop}+ days quiet`} />
        <StatCard label="Not started" value={counts.not_started} hint={`${pct(counts.not_started, eligible) ?? 0}% of those who can`} />
      </div>
      {eligible > 0 && <div className="card mt-4 p-5"><StatusBar counts={counts} total={eligible} /></div>}

      <Card title="Students" className="mt-5" pad={false}>
        <ModuleStudents report={report} initial={sp?.status} />
      </Card>

      <div className="mt-5 grid gap-5 xl:grid-cols-2 [&>*]:min-w-0">
        <Card title="Lessons" action={<span className="text-xs text-muted">Parts really played; skipping counts for nothing</span>}>
          {(report.lessons ?? []).length ? (
            <ol className="space-y-5">
              {report.lessons.map((l, i) => (
                <li key={l.id}>
                  <div className="flex flex-wrap items-baseline justify-between gap-x-3 gap-y-1 text-sm">
                    <span className="font-medium">{i + 1}. {l.title}</span>
                    <span className="text-muted">{l.started} started · {l.finished} finished{l.started > 0 && ` · ${l.avg_pct ?? 0}% watched on average`}</span>
                  </div>
                  {l.started > 0 ? <div className="mt-2"><DropOff title={l.title} values={curvePct(l.curve, l.started)} /></div>
                    : <p className="mt-1 text-xs text-muted">Nobody has played it yet.</p>}
                </li>
              ))}
            </ol>
          ) : <Empty title="No lessons yet" body="Add lessons in Content." />}
        </Card>

        <Card title="Quiz" action={quizzes[0] && <StudioLink href={`/admin/quizzes/${quizzes[0].id}`} className="inline-flex min-h-11 items-center gap-1 text-sm font-medium text-primary hover:underline">Answers per question <ExternalLink className="h-3.5 w-3.5" /></StudioLink>}>
          {quizzes.length ? (
            <div className="space-y-3">
              <p className="text-sm text-muted">{quizzes.map((q) => `${q.title} · ${q.questions} questions · pass mark ${q.pass_percent}%`).join(" | ")}</p>
              <Share label="Took the quiz" n={tried.length} of={eligible} hint={tried.length ? `${passed.length} passed (${pct(passed.length, tried.length)}% of those who tried) · average score ${quizAvg}% over all tries` : null} />
              <Names label="Passed" people={passed.sort(byName)} render={(s) => `best ${s.quiz.best}% · ${s.quiz.tries} ${s.quiz.tries === 1 ? "try" : "tries"} · ${day(s.quiz.last_at)}`} />
              <Names label="Tried, not passed yet" people={tried.filter((s) => !s.quiz.passed).sort(byName)} render={(s) => `best ${s.quiz.best}% · ${s.quiz.tries} ${s.quiz.tries === 1 ? "try" : "tries"}`} />
              <Names label="Not tried yet" people={students.filter((s) => !(s.quiz?.tries > 0)).sort(byName)} render={(s) => `${s.avg_pct ?? 0}% of the module watched`} />
            </div>
          ) : <Empty title="No published quiz" body="Add or publish one in Quizzes." />}
        </Card>

        <Card title="Assignments" action={(report.assignments ?? []).length > 0 && <StudioLink href="/admin/assignments" className="inline-flex min-h-11 items-center gap-1 text-sm font-medium text-primary hover:underline">Mark hand-ins <ExternalLink className="h-3.5 w-3.5" /></StudioLink>}>
          {(report.assignments ?? []).filter((a) => a.published).length ? (
            <div className="space-y-5">
              {report.assignments.filter((a) => a.published).map((a) => {
                const mine = (s) => (s.assignments ?? []).find((x) => x.id === a.id);
                const handed = students.filter(mine);
                const marked = handed.filter((s) => mine(s).status === "graded");
                const avg = marked.length ? Math.round(marked.reduce((n, s) => n + (mine(s).marks ?? 0), 0) / marked.length * 10) / 10 : null;
                return (
                  <div key={a.id}>
                    <p className="mb-2 text-sm font-medium">{a.title} <span className="font-normal text-muted">· out of {a.max_marks}{a.due_at ? ` · due ${day(a.due_at)}` : ""}</span></p>
                    <Share label="Handed in" n={handed.length} of={eligible} hint={`${marked.length} marked${avg != null ? ` · average ${avg}/${a.max_marks}` : ""} · ${handed.length - marked.length} waiting or sent back`} />
                    <Names label="Handed in" people={handed.sort(byName)} render={(s) => { const h = mine(s); return `${h.status === "graded" ? `marked ${h.marks}/${a.max_marks}` : h.status === "returned" ? "sent back" : "waiting to mark"} · ${day(h.at)}`; }} />
                    <Names label="Not handed in" people={students.filter((s) => !mine(s)).sort(byName)} />
                  </div>
                );
              })}
            </div>
          ) : <Empty title="No published assignment" body="Add or publish one in Assignments." />}
        </Card>

        <Card title="PDFs and files">
          {(report.pdfs ?? []).length ? (
            <div className="space-y-5">
              {report.pdfs.map((f) => {
                const mine = (s) => (s.pdfs ?? []).find((x) => x.id === f.id && (x.opens > 0 || x.downloads > 0));
                const opened = students.filter(mine);
                const opens = opened.reduce((n, s) => n + (mine(s).opens ?? 0), 0);
                const downloads = opened.reduce((n, s) => n + (mine(s).downloads ?? 0), 0);
                return (
                  <div key={f.id}>
                    <p className="mb-2 text-sm font-medium">{f.title} {f.mime !== "application/pdf" && <Badge>Image</Badge>}</p>
                    <Share label="Opened it" n={opened.length} of={eligible} hint={`${opens} opens · ${downloads} downloads`} />
                    <Names label="Opened" people={opened.sort(byName)} render={(s) => { const v = mine(s); return `${v.opens} open${v.opens === 1 ? "" : "s"}${v.downloads ? ` · ${v.downloads} download${v.downloads === 1 ? "" : "s"}` : ""} · last ${day(v.last_at)}`; }} />
                    <Names label="Not opened" people={students.filter((s) => !mine(s)).sort(byName)} />
                  </div>
                );
              })}
            </div>
          ) : <Empty title="No PDFs in this module" body="Attach them in Content → the module → Attachments." />}
        </Card>
      </div>
    </Shell>
  );
}

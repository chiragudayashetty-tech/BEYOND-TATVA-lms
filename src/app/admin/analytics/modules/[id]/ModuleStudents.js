"use client";

import { useMemo, useState } from "react";
import { Download, Search } from "lucide-react";
import { StudioLink } from "@/components/shell/NavLinks";
import { Badge, Empty, Progress } from "@/components/ui";
import { MODULE_STATUS, moduleCsvRows } from "@/lib/analytics";
import { downloadCsv } from "@/lib/csv";

// Stopped first: they are the ones to follow up. Then watching, not started, finished.
const LIST_ORDER = ["stopped", "watching", "not_started", "finished"];
const FILTERS = [["all", "All"], ["stopped", "Stopped"], ["watching", "Watching"], ["not_started", "Not started"], ["finished", "Finished"]];
const PAGE = 60;
const day = (iso) => (iso ? new Date(iso).toLocaleDateString("en-IN", { day: "numeric", month: "short", timeZone: "Asia/Kolkata" }) : null);

export default function ModuleStudents({ report, initial = "all" }) {
  const [filter, setFilter] = useState(FILTERS.some(([k]) => k === initial) ? initial : "all");
  const [query, setQuery] = useState("");
  const [shown, setShown] = useState(PAGE);
  const all = useMemo(() => report.students ?? [], [report.students]);
  const counts = useMemo(() => Object.fromEntries(FILTERS.map(([k]) => [k, k === "all" ? all.length : all.filter((s) => s.status === k).length])), [all]);
  const rows = useMemo(() => {
    const term = query.trim().toLowerCase();
    return all
      .filter((s) => (filter === "all" || s.status === filter) && (!term || `${s.name} ${s.school ?? ""} ${s.grade ?? ""}`.toLowerCase().includes(term)))
      .sort((a, b) => LIST_ORDER.indexOf(a.status) - LIST_ORDER.indexOf(b.status) || String(a.name).localeCompare(String(b.name)));
  }, [all, filter, query]);
  const assignments = report.assignments ?? [];
  const pdfCount = (report.pdfs ?? []).length;
  const slug = String(report.module?.title ?? "module").replace(/\W+/g, "-").toLowerCase();

  return (
    <div>
      <div className="flex flex-col gap-3 border-b border-border px-5 pb-4">
        <div className="-mx-5 overflow-x-auto px-5">
          <div className="flex w-max gap-1" role="tablist" aria-label="Show students">
            {FILTERS.map(([key, label]) => (
              <button key={key} type="button" role="tab" aria-selected={filter === key} onClick={() => { setFilter(key); setShown(PAGE); }}
                className={`inline-flex min-h-11 items-center gap-1.5 whitespace-nowrap rounded-xl px-3 text-sm font-medium transition ${filter === key ? "bg-primary-soft text-primary" : "text-muted hover:bg-surface-2"}`}>
                {key !== "all" && <span aria-hidden className={`h-2 w-2 rounded-full ${MODULE_STATUS[key].bar}`} />}
                {label} <span className="tabular-nums text-xs opacity-80">{counts[key]}</span>
              </button>
            ))}
          </div>
        </div>
        <div className="flex flex-col gap-2 sm:flex-row">
          <label className="relative flex-1">
            <span className="sr-only">Search students</span>
            <Search className="pointer-events-none absolute left-3 top-1/2 h-4 w-4 -translate-y-1/2 text-subtle" />
            <input className="input pl-9" placeholder="Search name, school or class" value={query} onChange={(e) => { setQuery(e.target.value); setShown(PAGE); }} />
          </label>
          <button type="button" className="btn-secondary" onClick={() => downloadCsv(`${slug}-${filter}.csv`, moduleCsvRows(report, rows))} disabled={!rows.length}>
            <Download className="h-4 w-4" /> CSV ({rows.length})
          </button>
        </div>
      </div>

      {rows.length === 0 ? (
        <div className="p-5"><Empty title="Nobody here" body={query ? "No student matches that search." : "No student is in this group right now."} /></div>
      ) : (
        <ul className="divide-y divide-border">
          {rows.slice(0, shown).map((s) => {
            const st = MODULE_STATUS[s.status] ?? MODULE_STATUS.not_started;
            const handed = (s.assignments ?? []).length;
            const marked = (s.assignments ?? []).filter((a) => a.status === "graded");
            const opened = (s.pdfs ?? []).filter((f) => f.opens > 0 || f.downloads > 0).length;
            return (
              <li key={s.id} className="px-5 py-3.5">
                <div className="flex flex-wrap items-center gap-x-2 gap-y-1">
                  <StudioLink href={`/admin/analytics/students/${s.id}`} className="min-w-0 truncate font-semibold hover:text-primary hover:underline">{s.name || "Student"}</StudioLink>
                  <Badge tone={st.tone}>{st.label}</Badge>
                  <span className="ml-auto text-xs text-muted">{s.last_at ? `Last active ${day(s.last_at)}` : "No activity yet"}</span>
                </div>
                <p className="mt-0.5 text-xs text-muted">{[s.school, s.grade && `Grade ${s.grade}${s.section ? ` ${s.section}` : ""}`].filter(Boolean).join(" · ") || "No school"}</p>
                <div className="mt-2 flex items-center gap-3">
                  <Progress value={s.avg_pct ?? 0} tone={s.status === "finished" ? "success" : s.status === "stopped" ? "danger" : "primary"} className="h-1.5 flex-1" />
                  <span className="shrink-0 text-xs tabular-nums text-muted">{s.avg_pct ?? 0}% · {s.lessons_done}/{s.lessons_total} lessons</span>
                </div>
                <div className="mt-2 flex flex-wrap gap-1.5 text-xs">
                  {s.at_lesson && s.status !== "finished" && <Badge>On: {s.at_lesson.title} · {s.at_lesson.pct}%</Badge>}
                  {s.quiz?.tries > 0
                    ? <Badge tone={s.quiz.passed ? "success" : "warning"}>Quiz {s.quiz.passed ? "passed" : "not passed"} · best {s.quiz.best}% · {s.quiz.tries} {s.quiz.tries === 1 ? "try" : "tries"}</Badge>
                    : (report.quizzes ?? []).some((q) => q.published) && <Badge>Quiz not tried</Badge>}
                  {assignments.length > 0 && (handed
                    ? <Badge tone={marked.length ? "success" : "primary"}>{marked.length ? `Marked ${marked.map((a) => `${a.marks}/${assignments.find((x) => x.id === a.id)?.max_marks ?? "?"}`).join(", ")}` : "Handed in, not marked"}</Badge>
                    : <Badge>No hand-in</Badge>)}
                  {pdfCount > 0 && <Badge tone={opened ? "primary" : "neutral"}>PDFs opened {opened}/{pdfCount}</Badge>}
                </div>
              </li>
            );
          })}
        </ul>
      )}
      {rows.length > shown && (
        <div className="border-t border-border p-4 text-center">
          <button type="button" className="btn-secondary" onClick={() => setShown((n) => n + PAGE * 4)}>Show more ({rows.length - shown} left)</button>
        </div>
      )}
    </div>
  );
}

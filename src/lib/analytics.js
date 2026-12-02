// Studio → Analytics helpers. The heavy counting runs in the database (admin_funnel, admin_module_overview,
// admin_module_report, admin_student_scores); these only label and shape the results for the pages.

export const pct = (n, d) => (d > 0 ? Math.round((n / d) * 100) : null);

export function conversionPercent(previous, next) {
  return previous > 0 ? Math.round((next / previous) * 100) : null;
}

export function funnelRates(stages) {
  const signupCount = stages.find((stage) => stage.key === "signedUp")?.count ?? 0;
  return stages.map((stage, index) => ({
    ...stage,
    ofSignups: signupCount ? Math.round(stage.count / signupCount * 100) : null,
    conversion: index === 0 ? null : conversionPercent(stages[index - 1].count, stage.count),
  }));
}

// admin_funnel counts → the Student journey stages, in order.
export function funnelStages(c = {}) {
  return funnelRates([
    { key: "signedUp", label: "Signed up", count: c.signed_up ?? 0 },
    { key: "started", label: "Started Module 0", count: c.started ?? 0 },
    { key: "finished", label: "Finished Module 0", count: c.finished ?? 0 },
    { key: "attemptedQuiz", label: "Attempted quiz", count: c.attempted_quiz ?? 0 },
    { key: "passedQuiz", label: "Passed quiz", count: c.passed_quiz ?? 0 },
    { key: "openedResource", label: "Opened PDF", count: c.opened_pdf ?? 0 },
    { key: "bought", label: "Bought", count: c.bought ?? 0 },
  ]);
}

// Students to nudge, from admin_student_scores rows: started lessons but no learning for `idleDays`, or
// signed up `idleDays` ago and never started a lesson. Students who finished every lesson are left out.
// last_active is an IST date ("2026-11-14"); its whole day counts. Longest idle first.
export function nudgeList(students, now = Date.now(), idleDays = 7) {
  const DAY = 86_400_000;
  const out = [];
  for (const s of students) {
    if (s.lessons_total > 0 && s.lessons_completed >= s.lessons_total) continue;
    const last = s.last_active ? Date.parse(`${s.last_active}T23:59:59+05:30`) : 0;
    if (!s.lessons_started) {
      if (now - Date.parse(s.signed_up_at) >= idleDays * DAY) out.push({ ...s, reason: "Never started", last: null });
    } else if (now - last >= idleDays * DAY) {
      out.push({ ...s, reason: "Stopped watching", last: s.last_active ?? null });
    }
  }
  return out.sort((a, b) => (a.last ? Date.parse(a.last) : 0) - (b.last ? Date.parse(b.last) : 0));
}

// ── Modules (admin_module_overview / admin_module_report) ────────────────────
export const MODULE_STATUS = {
  finished: { label: "Finished", tone: "success", bar: "bg-success" },
  watching: { label: "Watching", tone: "primary", bar: "bg-primary" },
  stopped: { label: "Stopped", tone: "danger", bar: "bg-danger" },
  not_started: { label: "Not started", tone: "neutral", bar: "bg-border" },
};
export const STATUS_ORDER = ["finished", "watching", "stopped", "not_started"];

// "Stopped" = started, not finished, no activity in that module for this many days.
export const STOP_DAYS = [3, 7, 14];
export const stopDays = (value) => (STOP_DAYS.includes(Number(value)) ? Number(value) : 7);

// Module 0 is the free one; "Coming soon" = content date in 2099.
export const moduleName = (m) => `Module ${m.position} · ${m.title}`;
export const comingSoon = (m) => Boolean(m.release_at) && new Date(m.release_at).getUTCFullYear() >= 2099;

// Drop-off curve: student counts per tenth of the video → % of the lesson's starters.
export const curvePct = (curve = [], started = 0) => curve.map((n) => pct(n, started) ?? 0);

const day = (iso) => (iso ? new Date(iso).toLocaleDateString("en-IN", { day: "numeric", month: "short", year: "numeric", timeZone: "Asia/Kolkata" }) : "");

// One CSV row per student of a module report (first row = headings).
export function moduleCsvRows(report, students = report.students ?? []) {
  const assignments = report.assignments ?? [];
  const pdfs = report.pdfs ?? [];
  return [
    ["Student", "School", "Grade", "Status", "Lessons finished", "Average % watched", "On lesson", "Last active",
      "Quiz tries", "Quiz best %", "Quiz average %", "Quiz passed",
      ...assignments.map((a) => `Assignment: ${a.title}`), ...pdfs.map((f) => `PDF opens: ${f.title}`)],
    ...students.map((s) => {
      const hand = new Map((s.assignments ?? []).map((a) => [a.id, a]));
      const seen = new Map((s.pdfs ?? []).map((f) => [f.id, f]));
      return [
        s.name, s.school ?? "", s.grade ?? "", MODULE_STATUS[s.status]?.label ?? s.status,
        `${s.lessons_done}/${s.lessons_total}`, s.avg_pct ?? 0,
        s.at_lesson ? `${s.at_lesson.title} (${s.at_lesson.pct}%)` : "", day(s.last_at),
        s.quiz?.tries ?? 0, s.quiz?.best ?? "", s.quiz?.avg ?? "", s.quiz?.tries ? (s.quiz.passed ? "Yes" : "No") : "",
        ...assignments.map((a) => {
          const h = hand.get(a.id);
          return !h ? "Not handed in" : h.status === "graded" ? `Marked ${h.marks}/${a.max_marks}` : h.status === "returned" ? "Sent back" : "Waiting to mark";
        }),
        ...pdfs.map((f) => seen.get(f.id)?.opens ?? 0),
      ];
    }),
  ];
}

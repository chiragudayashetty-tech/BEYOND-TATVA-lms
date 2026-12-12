import Link from "next/link";
import { notFound } from "next/navigation";
import Shell from "@/components/shell/Shell";
import { Badge, Card, Empty, PageTitle, Progress, StatCard } from "@/components/ui";
import { requireAdmin } from "@/lib/supabase/server";
import { createAdminClient } from "@/lib/supabase/admin";
import LeadDetails from "../../../LeadDetails";
import WhatsAppPerson from "../../../WhatsAppPerson";
import V3DecisionLog from "../../../automations/V3DecisionLog";

export const metadata = { title: "Student activity · Analytics · Beyond Tatva" };

const pct = (n, d) => d > 0 ? Math.round(n / d * 100) : null;
const date = (value) => value ? new Date(value).toLocaleDateString("en-IN", { timeZone: "Asia/Kolkata", day: "numeric", month: "short", year: "numeric" }) : "–";

export default async function StudentActivityPage({ params }) {
  const { id } = await params;
  if (!/^[0-9a-f-]{36}$/i.test(id)) notFound();
  // The login email/phone come from the service role, so the real admin check (is_admin) runs first.
  // Then every read at once: one round trip instead of three.
  const { supabase } = await requireAdmin();
  const [{ details, profile: waPerson }, { data, error }, { data: duplicateGroups }, { data: leads }, { data: watchRows }, { data: lessonRows }] = await Promise.all([
    studentDetails(supabase, id),
    supabase.rpc("admin_student_activity", { p_student_id: id }),
    supabase.rpc("admin_duplicate_candidates"),
    supabase.from("leads").select("*").eq("student_id", id).order("updated_at", { ascending: false }),
    supabase.from("lesson_progress").select("lesson_id, watched_pct, completed_at").eq("student_id", id),
    supabase.from("lessons").select("id, title, position, chapters(position)"),
  ]);
  if (error && /Student not found/i.test(error.message)) notFound();
  if (!data) return <Shell roles={["admin"]}><Empty title="Student activity unavailable" body="We couldn't load this student's activity. Please try again." /></Shell>;
  const summary = data.summary;
  if (!summary) notFound();
  const extraLogin = (duplicateGroups ?? []).flatMap((group) => group.accounts ?? []).find((account) => account.duplicate_of === id);
  // What the student actually did, in plain counts. Bars fill by %; points only in the total score.
  const watched = new Map((watchRows ?? []).map((row) => [row.lesson_id, row.completed_at ? 100 : row.watched_pct ?? 0]));
  const modules = (lessonRows ?? []).slice().sort((a, b) => (a.chapters?.position ?? 0) - (b.chapters?.position ?? 0) || a.position - b.position)
    .map((lesson) => [lesson.title, watched.has(lesson.id) ? `${watched.get(lesson.id)}% watched` : "Not started", watched.get(lesson.id) ?? 0]);
  const pctOf = (n, d) => (d > 0 ? Math.round((n / d) * 100) : 0);
  const parts = [
    ...modules,
    summary.quizzes_total > 0 && ["Quizzes", summary.quiz_attempts ? `${summary.quizzes_passed} of ${summary.quizzes_total} passed · average ${summary.quiz_avg_best_pct ?? 0}%` : "Not tried yet", summary.quiz_avg_best_pct ?? 0],
    summary.checkpoints_answered > 0 && ["Questions in videos", `${summary.checkpoints_correct} of ${summary.checkpoints_answered} right`, pctOf(summary.checkpoints_correct, summary.checkpoints_answered)],
    summary.assignments_total > 0 && ["Assignments", `${summary.assignments_submitted} of ${summary.assignments_total} handed in`, pctOf(summary.assignments_submitted, summary.assignments_total)],
    summary.resources_total > 0 && ["PDFs and resources", `${summary.resources_opened} of ${summary.resources_total} opened`, pctOf(summary.resources_opened, summary.resources_total)],
  ].filter(Boolean);
  const timeline = [...(data.timeline ?? [])].sort((a, b) => new Date(b.at) - new Date(a.at));
  const kindLabel = { lesson_completed: "Finished lesson", quiz_passed: "Passed quiz", quiz_failed: "Tried quiz", assignment_submitted: "Handed in assignment", resource_opened: "Opened a resource", course_access: "Course access added", signed_up: "Created an account" };

  return <Shell roles={["admin"]}>
    <PageTitle title={summary.full_name || "Student"} subtitle={[summary.school, summary.grade && `Grade ${summary.grade}`, `Signed up ${date(summary.signed_up_at)}`].filter(Boolean).join(" · ")}>
      <Link className="btn-secondary" href="/admin/analytics/students">All students</Link>
    </PageTitle>
    {extraLogin?.email && <p className="mb-5 rounded-xl border border-primary/20 bg-primary-soft p-3 text-sm"><span className="font-semibold">Also logs in with:</span> <span className="break-all">{extraLogin.email}</span></p>}
    <Card title="WhatsApp details" className="mb-5"><WhatsAppPerson studentId={id} tags={waPerson?.wa_tags} language={waPerson?.wa_language}/></Card>
    <Card title="WhatsApp automations" className="mb-5"><V3DecisionLog student={id} /></Card>
    <div className="mb-5 grid grid-cols-2 gap-3 sm:grid-cols-3 xl:grid-cols-6">
      <StatCard label="Learning score" value={`${summary.score ?? 0}/100`} hint="Watching, quizzes, assignments, resources" />
      <StatCard label="Lessons finished" value={`${summary.lessons_completed}/${summary.lessons_total}`} hint={`${summary.watch_minutes ?? 0} minutes watched`} />
      <StatCard label="Quizzes passed" value={`${summary.quizzes_passed}/${summary.quizzes_total}`} hint={summary.quiz_avg_best_pct == null ? "No published quizzes" : `Average score ${summary.quiz_avg_best_pct}% (all tries)`} />
      <StatCard label="Assignments" value={`${summary.assignments_submitted}/${summary.assignments_total}`} hint={`${summary.assignments_graded} marked`} />
      <StatCard label="Resources opened" value={`${summary.resources_opened}/${summary.resources_total}`} hint={`${summary.resource_downloads} downloads`} />
      <StatCard label="Last active" value={summary.last_active ? date(summary.last_active) : <span title="No tracked learning activity yet">–</span>} hint={`${summary.active_days_30} active days in 30d`} />
    </div>
    <Card title="All details" className="mb-5">
      <dl className="grid gap-x-6 gap-y-3 text-sm sm:grid-cols-2 xl:grid-cols-3">
        {details.map(([k, v]) => <div key={k} className="min-w-0"><dt className="text-xs text-muted">{k}</dt><dd className="break-words font-medium">{v || "–"}</dd></div>)}
      </dl>
    </Card>
    {(leads ?? []).length > 0 && <div className="mb-5 space-y-5">{leads.map((lead) => <LeadDetails key={lead.id} lead={lead} />)}</div>}
    <div className="grid gap-5 xl:grid-cols-2">
      <Card title={`Learning score · ${summary.score ?? 0}/100`}>
        <div className="space-y-3">{parts.map(([label, text, pct]) => <div key={label}><div className="mb-1 flex justify-between gap-2 text-sm"><span>{label}</span><span className="text-right text-muted">{text}</span></div><Progress value={pct} /></div>)}</div>
        <p className="mt-4 text-xs text-muted">The score mixes how much of each module was really watched (half the score), quiz results, questions in videos, assignments and resources.</p>
      </Card>
      <Card title="Lesson progress">
        {data.lessons?.length ? <div className="max-h-[28rem] space-y-2 overflow-y-auto">{data.lessons.map((lesson, index) => <div key={`${lesson.module}-${lesson.position}-${index}`} className="flex flex-wrap items-center justify-between gap-2 rounded-xl bg-surface-2 p-3"><div className="min-w-0"><div className="font-medium">Module {lesson.module} · {lesson.lesson}</div><div className="text-xs text-muted">{lesson.minutes_watched} minutes watched</div></div><Badge tone={lesson.completed_at ? "success" : "neutral"}>{lesson.completed_at ? `Finished ${date(lesson.completed_at)}` : "Not finished"}</Badge></div>)}</div> : <Empty title="No lessons yet" body="Lesson progress will show here." />}
      </Card>
      <Card title="Quiz results">
        {data.quizzes?.length ? <div className="overflow-x-auto"><table className="w-full min-w-[520px] text-left text-sm"><thead className="text-xs text-muted"><tr><th className="py-2">Quiz</th><th className="py-2">Attempts</th><th className="py-2">Best</th><th className="py-2">First try</th></tr></thead><tbody className="divide-y divide-border">{data.quizzes.map((quiz, i) => <tr key={`${quiz.quiz}-${i}`}><td className="py-3">M{quiz.module} · {quiz.quiz}</td><td className="py-3">{quiz.attempts ?? 0}</td><td className="py-3">{quiz.best_pct == null ? "–" : `${quiz.best_pct}%`}</td><td className="py-3">{quiz.first_try_passed == null ? "–" : quiz.first_try_passed ? "Passed" : "Not passed"}</td></tr>)}</tbody></table></div> : <Empty title="No quiz results" body="Quiz attempts will show here." />}
      </Card>
      <Card title="Assignments">
        {data.assignments?.length ? <div className="space-y-2">{data.assignments.map((assignment, i) => <div key={`${assignment.assignment}-${i}`} className="flex flex-wrap justify-between gap-2 rounded-xl bg-surface-2 p-3"><span>{assignment.assignment}</span><span className="text-sm text-muted">{assignment.marks == null ? assignment.status || "Not submitted" : `${assignment.marks}/${assignment.max_marks}`}</span></div>)}</div> : <Empty title="No assignments yet" body="Submissions and marks will show here." />}
      </Card>
      <Card title="PDFs and resources">
        {data.resources?.length ? <div className="space-y-2">{data.resources.map((resource, i) => <div key={`${resource.resource}-${i}`} className="flex flex-wrap justify-between gap-2 rounded-xl bg-surface-2 p-3"><span>Module {resource.module} · {resource.resource}</span><span className="text-sm text-muted">{resource.opens} opens · {resource.downloads} downloads</span></div>)}</div> : <Empty title="No resources opened" body="Resource views will appear here when tracked." />}
      </Card>
      <Card title="Activity timeline">
        {timeline.length ? <ol className="max-h-[28rem] divide-y divide-border overflow-y-auto">{timeline.map((event, i) => <li key={`${event.at}-${i}`} className="py-3"><div className="font-medium">{kindLabel[event.kind] ?? "Learning activity"}{event.detail ? ` · ${event.detail}` : ""}</div><div className="text-xs text-muted">{new Date(event.at).toLocaleString("en-IN", { timeZone: "Asia/Kolkata", dateStyle: "medium", timeStyle: "short" })}</div></li>)}</ol> : <Empty title="No activity yet" body="The learning timeline will appear here." />}
      </Card>
    </div>
  </Shell>;
}

// Everything collected about a student, for Studio only (admin checked above). Email comes from the auth account.
async function studentDetails(supabase, id) {
  const [{ data: p }, { data: access }, { data: purchases }, auth] = await Promise.all([
    supabase.from("profiles").select("*").eq("id", id).maybeSingle(),
    supabase.from("course_access").select("source, reference, granted_at").eq("student_id", id),
    supabase.from("purchases").select("reference, amount_paise, status, created_at").eq("claimed_by", id),
    createAdminClient().auth.admin.getUserById(id).catch(() => ({ data: null })),
  ]);
  const u = auth?.data?.user;
  const when = (v) => v ? new Date(v).toLocaleString("en-IN", { timeZone: "Asia/Kolkata", day: "numeric", month: "short", year: "numeric", hour: "numeric", minute: "2-digit" }) : null;
  const details = [
    ["Full name", p?.full_name], ["Login email", u?.email], ["Login phone", u?.phone && `+${u.phone}`],
    ["Signs in with", u?.app_metadata?.providers?.join(", ")], ["Last sign-in", when(u?.last_sign_in_at)],
    ["Class", p?.grade], ["School", p?.school_name], ["Parent WhatsApp", p?.guardian_phone], ["Student phone", p?.student_phone],
    ["Account set up by", p?.signed_up_by], ["Parent consent", when(p?.guardian_consent_at) && `${when(p.guardian_consent_at)}${p.consent_by ? ` (by ${p.consent_by})` : ""}`],
    ["Came from", [p?.signup_source, p?.signup_utm?.utm_source, p?.signup_utm?.utm_campaign].filter(Boolean).join(" · ")],
    ["Course access", (access ?? []).map((a) => `${a.source}${a.reference ? ` (${a.reference})` : ""} · ${when(a.granted_at)}`).join("; ")],
    ["Payments", (purchases ?? []).map((e) => `₹${(e.amount_paise ?? 0) / 100} · ${e.status} · ${when(e.created_at)}`).join("; ")],
    ["Leaderboard", p?.leaderboard_hidden ? "Hidden" : "Shown"], ["Account created", when(p?.created_at ?? u?.created_at)],
    ["Test account", p?.is_test ? "Yes: left out of every Studio number" : null],
  ];
  return { details, profile: p };
}

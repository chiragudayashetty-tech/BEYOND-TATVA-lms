import Link from "next/link";
import { AlertTriangle, ArrowRight, CalendarClock, ChartLine, CheckCircle2, Clapperboard, ClipboardCheck, Contact, Film, Flag, GraduationCap, KeyRound, ListChecks, ReceiptText, School, UserCheck, Users, Workflow } from "lucide-react";
import Shell from "@/components/shell/Shell";
import { Badge, Card, IconTile, StatCard } from "@/components/ui";
import { iconFor } from "@/components/course";
import { fmtPremiere, isReleased, nextPremiere } from "@/lib/catalog";
import { getStudioCourse } from "@/lib/data";
import { adminPage, isPreview } from "@/lib/supabase/server";
import PriceEditor from "./PriceEditor";
import { StudioLink } from "@/components/shell/NavLinks";

export const metadata = { title: "Studio · Beyond Tatva" };

// Studio home's map of every section, in the same colours as the sidebar (nav.js tones).
const groups = [
  { title: "Teach", tone: "teach", items: [
    { href: "/admin/content", icon: Clapperboard, title: "Content", body: "Course, modules, lessons, videos and premiere dates" },
    { href: "/admin/quizzes", icon: ListChecks, title: "Quizzes", body: "One quiz per module: questions, pass mark, and each student's results" },
    { href: "/admin/assignments", icon: ClipboardCheck, title: "Assignments", body: "Set work per module and mark what students hand in" },
  ] },
  { title: "Students and payments", tone: "people", items: [
    { href: "/admin/enrollments", icon: UserCheck, title: "Enrollments", body: "Website payments, manual enrollments and refunds" },
    { href: "/admin/reconcile", icon: ReceiptText, title: "Reconciliation", body: "Check payments against access: who paid and who can watch" },
    { href: "/admin/people", icon: GraduationCap, title: "Schools and people", body: "Schools, join codes, classes, teachers and students" },
    { href: "/admin/access", icon: KeyRound, title: "School keys", body: "Make access keys for a school and upload a class list" },
    { href: "/admin/races", icon: Flag, title: "Races and batches", body: "After a workshop: school batch start date and class competition" },
  ] },
  { title: "Grow", tone: "grow", items: [
    { href: "/admin/pipeline", icon: Contact, title: "Pipeline", body: "Leads to paid: who signed in, watched Module 0 and bought" },
    { href: "/admin/outreach", icon: School, title: "School outreach", body: "Schools to approach: calls, visits and the next follow-up" },
    { href: "/admin/analytics", icon: ChartLine, title: "Analytics", body: "Funnel, each module (started, finished, stopped), students and schools" },
    { href: "/admin/automations", icon: Workflow, title: "WhatsApp", body: "Messages through AiSensy: auto-send, history, failed" },
  ] },
];
const hoverBorder = { teach: "hover:border-teach/40", people: "hover:border-people/40", grow: "hover:border-grow/40" };
const dot = { teach: "bg-teach", people: "bg-people", grow: "bg-grow" };

export default async function AdminPage() {
  // Everything at once, side by side with the admin check: one database round trip instead of three.
  const { course, stats: s, withVideo, dueNotes } = await adminPage(async (supabase) => {
    const [course, { data: stats }, { count: withVideo }, { data: dueNotes }] = await Promise.all([
      getStudioCourse(),
      supabase.rpc("admin_stats"),
      supabase.from("lesson_media").select("lesson_id", { count: "exact", head: true }),
      supabase.from("crm_notes").select("id, student_id, lead_id, body, follow_up_at").is("done_at", null).lte("follow_up_at", new Date().toISOString()).order("follow_up_at").limit(8),
    ]);
    return { course, stats, withVideo, dueNotes };
  });
  const stats = s ?? {};
  const next = nextPremiere(course);

  return (
    <Shell roles={["admin"]} greeting>
      {isPreview && (
        <div className="mb-4 flex items-center gap-3 rounded-2xl border border-warning/30 bg-warning-soft p-4 text-sm">
          <AlertTriangle className="h-5 w-5 shrink-0 text-warning" /> Local preview: numbers show as 0 and changes won&apos;t save. Sign in with your Studio account to manage real data.
        </div>
      )}

      <PriceEditor price={course.price} listPrice={course.listPrice} />

      <div className="grid grid-cols-2 gap-3 sm:gap-4 xl:grid-cols-4">
        <StatCard label="Students" value={stats.students ?? 0} hint={`${stats.teachers ?? 0} teachers`} icon={Users} tone="people" />
        <StatCard label="Full access" value={stats.unlocked ?? 0} hint={`${stats.enrollments_claimed ?? 0} paid · ${stats.keys_used ?? 0} keys`} icon={KeyRound} tone="people" />
        <StatCard label="Lessons completed" value={stats.lessons_completed ?? 0} hint="All students, all time" icon={CheckCircle2} tone="teach" />
        <StatCard label="To mark" value={stats.to_review ?? 0} hint={`${stats.enrollments_pending ?? 0} paid, not signed in yet`} icon={ClipboardCheck} tone="teach" />
      </div>

      <div className="mt-6 grid gap-6 lg:grid-cols-3 [&>*]:min-w-0">
        {groups.map((g) => (
          <section key={g.title}>
            <h2 className="mb-2 flex items-center gap-2 text-xs font-semibold uppercase tracking-wider text-muted">
              <span className={`h-2 w-2 rounded-full ${dot[g.tone]}`} />{g.title}
            </h2>
            <ul className="space-y-2">
              {g.items.map((x) => (
                <li key={x.href}>
                  <StudioLink href={x.href} className={`card lift flex items-center gap-3 p-3 ${hoverBorder[g.tone]}`}>
                    <IconTile icon={x.icon} size="sm" tone={g.tone} />
                    <div className="min-w-0 flex-1">
                      <div className="text-sm font-semibold">{x.title}</div>
                      <div className="truncate text-xs text-muted">{x.body}</div>
                    </div>
                    <ArrowRight className="h-4 w-4 shrink-0 text-subtle" />
                  </StudioLink>
                </li>
              ))}
            </ul>
          </section>
        ))}
      </div>

      <div className="mt-6 grid gap-6 xl:grid-cols-[1.3fr_1fr] [&>*]:min-w-0">
        <Card title="Release schedule" action={<Link href="/admin/content" className="inline-flex min-h-11 min-w-11 items-center justify-end text-sm font-medium text-primary hover:underline">Edit</Link>}>
          <ul className="divide-y divide-border">
            {course.modules.map((m) => {
              const out = isReleased(m);
              return (
                <li key={m.id} className="flex flex-wrap items-center gap-3 py-3 first:pt-0 last:pb-0">
                  <IconTile icon={iconFor(m)} tone={out ? "teach" : "neutral"} />
                  <div className="min-w-0 flex-1">
                    <div className="truncate text-sm font-semibold">Module {m.n}: {m.title}</div>
                    <div className="text-xs text-muted">{m.lessons.length} lessons · {fmtPremiere(m.release)}</div>
                  </div>
                  {m.free && <Badge tone="success">Free</Badge>}
                  <Badge tone={out ? "success" : "primary"}>{out ? "Live" : "Scheduled"}</Badge>
                </li>
              );
            })}
          </ul>
        </Card>

        <div className="space-y-4">
          {dueNotes?.length > 0 && <Card title={`Follow-ups due (${dueNotes.length})`}>
            <ul className="divide-y divide-border">{dueNotes.map((note) => <li key={note.id} className="py-2 first:pt-0 last:pb-0"><Link href={`/admin/pipeline?followups=1`} className="block min-h-11 py-2"><span className="block text-sm font-medium">{note.body}</span><span className="text-xs text-muted">{new Date(note.follow_up_at).toLocaleString("en-IN", { timeZone: "Asia/Kolkata", dateStyle: "medium", timeStyle: "short" })}</span></Link></li>)}</ul>
          </Card>}
          {next && (
            <div className="card flex items-center gap-4 p-5">
              <IconTile icon={CalendarClock} tone="teach" />
              <div>
                <div className="text-sm text-muted">Next premiere</div>
                <div className="font-semibold">Module {next.n}: {next.title}</div>
                <div className="text-sm text-muted">{fmtPremiere(next.release)}</div>
              </div>
            </div>
          )}
          <div className="card flex items-center gap-4 p-5">
            <IconTile icon={Film} tone="teach" />
            <div>
              <div className="text-sm text-muted">Lessons with a video</div>
              <div className="font-semibold">{isPreview ? "Sign in to see" : `${withVideo ?? 0} of ${course.lessonCount}`}</div>
            </div>
          </div>
        </div>
      </div>
    </Shell>
  );
}

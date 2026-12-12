import Link from "next/link";
import { Crown } from "lucide-react";
import Shell from "@/components/shell/Shell";
import AnalyticsNav from "../AnalyticsNav";
import { Badge, Card, Empty, PageTitle, StatCard } from "@/components/ui";
import { requireAdmin } from "@/lib/supabase/server";
import LeaderboardEdit from "./LeaderboardEdit";

export const metadata = { title: "Leaderboard · Analytics · Beyond Tatva" };

const UUID = /^[0-9a-f-]{36}$/i;
const cell = "px-3 py-3";
const num = `${cell} text-right tabular-nums`;

// Studio view of the student leaderboard: real names, both ranks, AI points by source, and why anyone is off the board.
export default async function LeaderboardPage({ searchParams }) {
  const params = await searchParams;
  const school = UUID.test(params?.school ?? "") ? params.school : null;
  const all = params?.all === "1";
  const q = String(params?.q ?? "").trim().slice(0, 60);
  const { supabase } = await requireAdmin();
  const [{ data, error }, { data: schools }, { data: adjustmentRows }] = await Promise.all([
    supabase.rpc("admin_leaderboard", { p_school: school, p_include_all: all }),
    supabase.from("schools").select("id, name").order("name"),
    supabase.from("xp_adjustments").select("id, student_id, points, reason, created_at").order("created_at", { ascending: false }),
  ]);
  const adjustments = new Map();
  for (const a of adjustmentRows ?? []) adjustments.set(a.student_id, [...(adjustments.get(a.student_id) ?? []), a]);
  const rows = (data ?? []).filter((row) => !q || row.full_name.toLowerCase().includes(q.toLowerCase()));
  const onBoard = rows.filter((row) => !row.off_board);
  const hidden = rows.filter((row) => row.off_board === "Hidden").length;
  const total = onBoard.reduce((sum, row) => sum + row.xp, 0);
  const top = onBoard[0];
  const schoolName = school && schools?.find((s) => s.id === school)?.name;

  return <Shell roles={["admin"]}>
    <PageTitle title="Leaderboard" subtitle={`${schoolName ?? "All schools"}. Students see first name + last initial; you see full names.`}>
      <Link className="btn-secondary" href="/leaderboard?scope=overall">Student view</Link>
    </PageTitle>
    <AnalyticsNav active="leaderboard" />

    <form className="mb-5 grid gap-3 sm:grid-cols-[1fr_1fr_auto_auto] sm:items-end" action="/admin/analytics/leaderboard">
      <label className="label">School
        <select name="school" defaultValue={school ?? ""} className="input mt-1">
          <option value="">All schools</option>
          {(schools ?? []).map((s) => <option key={s.id} value={s.id}>{s.name}</option>)}
        </select>
      </label>
      <label className="label">Name
        <input name="q" defaultValue={q} className="input mt-1" placeholder="Search a student" />
      </label>
      <label className="flex min-h-11 items-center gap-2 text-sm">
        <input type="checkbox" name="all" value="1" defaultChecked={all} className="h-5 w-5" /> Show students off the board
      </label>
      <button className="btn-primary min-h-11" type="submit">Apply</button>
    </form>

    {error ? <Card><Empty title="Leaderboard unavailable" body="The leaderboard could not be loaded. Please try again." /></Card> : <>
      <div className="mb-5 grid grid-cols-2 gap-3 lg:grid-cols-4">
        <StatCard label="On the board" value={onBoard.length} hint="Enrolled, real, has AI points" />
        <StatCard label="Hidden" value={hidden} hint="By the student or by you" />
        <StatCard label="Top learner" value={top ? `${top.xp} pts` : "–"} hint={top ? `${top.full_name}${top.school ? ` · ${top.school}` : ""}` : "No one yet"} />
        <StatCard label="Average AI points" value={onBoard.length ? Math.round(total / onBoard.length) : "–"} hint="Students on the board" />
      </div>

      <Card title={`${rows.length} students`}>
        {rows.length === 0 ? <Empty title="No students here" body={all ? "No students match these filters." : "No one has AI points yet. Tick “Show students off the board” to see everyone."} /> :
        <div className="overflow-x-auto"><table className="w-full min-w-[1100px] text-left text-sm">
          <thead className="bg-surface-2 text-xs text-muted"><tr>
            {["Overall", "School rank", "Student", "Students see", "School", "Class", "In-video", "Quizzes", "Modules", "Assignments", "Bonus", "Total", "Status", ""].map((h, i) =>
              <th key={h} className={`${cell} ${i >= 6 && i <= 11 ? "text-right" : ""}`}>{h}</th>)}
          </tr></thead>
          <tbody className="divide-y divide-border">{rows.map((row) => <tr key={row.student_id} className="hover:bg-surface-2/60">
            <td className={`${cell} font-semibold`}>{row.overall_rank ? <span className="inline-flex items-center gap-1">{row.overall_rank === 1 && <Crown className="h-4 w-4 fill-warning text-warning" aria-label="Top learner" />}#{row.overall_rank}</span> : "–"}</td>
            <td className={cell}>{row.school_rank ? `#${row.school_rank}` : "–"}</td>
            <td className={`${cell} font-semibold`}><Link href={`/admin/analytics/students/${row.student_id}`} className="text-primary hover:underline">{row.full_name}</Link></td>
            <td className={`${cell} text-muted`}>{row.display_name}</td>
            <td className={cell}>{row.school ?? "–"}</td>
            <td className={cell}>{row.grade ? `${row.grade}${row.section ?? ""}` : "–"}</td>
            <td className={num}>{row.checks}</td>
            <td className={num}>{row.quizzes}</td>
            <td className={num}>{row.modules}</td>
            <td className={num}>{row.assignments}</td>
            <td className={num}>{row.bonus ? (row.bonus > 0 ? `+${row.bonus}` : row.bonus) : 0}</td>
            <td className={`${num} font-semibold`}>{row.xp}</td>
            <td className={cell}>{row.off_board ? <Badge tone={row.off_board === "Hidden" ? "warning" : "neutral"}>{row.off_board}</Badge> : <Badge tone="success">On board</Badge>}</td>
            <td className={cell}><LeaderboardEdit row={row} adjustments={adjustments.get(row.student_id) ?? []} /></td>
          </tr>)}</tbody>
        </table></div>}
        <p className="mt-3 text-xs text-muted">AI points come from right in-video answers, quizzes, finished modules (100 each) graded assignments and bonus points you give here. Ranks match what students see; ties share a rank.</p>
      </Card>
    </>}
  </Shell>;
}

import Link from "next/link";
import { ArrowLeft, Crown, LockKeyhole } from "lucide-react";
import Shell from "@/components/shell/Shell";
import { Badge, Card } from "@/components/ui";
import { createClient } from "@/lib/supabase/server";

export const metadata = { title: "Leaderboard · Beyond Tatva" };

const scopes = [
  ["school", "My school"],
  ["overall", "Overall"],
];

const tabClass = (active) =>
  `flex min-h-11 flex-1 items-center justify-center rounded-xl px-2 text-sm font-semibold ${active ? "bg-primary text-primary-fg" : "text-muted"}`;

export default async function Leaderboard({ searchParams }) {
  const scope = (await searchParams)?.scope === "overall" ? "overall" : "school";
  const supabase = await createClient();
  const [{ data: enrollment, error: enrollmentError }, { data: rows, error: boardError }] = await Promise.all([
    supabase.rpc("my_enrollment_status"),
    supabase.rpc("leaderboard", { p_scope: scope }),
  ]);
  const enrolled = enrollment?.enrolled;
  const unavailable = Boolean(enrollmentError || boardError || !Array.isArray(rows));

  return (
    <Shell roles={["student"]}>
      <Link href="/browse" className="btn-ghost -ml-3 mb-2"><ArrowLeft className="h-4 w-4" /> Home</Link>
      <header className="mb-4">
        <h1 className="text-2xl font-semibold">Leaderboard</h1>
        <p className="mt-1 text-sm text-muted">See how you&apos;re doing with learners at your school and across the course.</p>
      </header>

      <nav className="mb-4 flex gap-1 rounded-2xl bg-surface-2 p-1" aria-label="Leaderboard group">
        {scopes.map(([id, label]) => (
          <Link key={id} href={`/leaderboard?scope=${id}`} className={tabClass(scope === id)} aria-current={scope === id ? "page" : undefined}>
            {label}
          </Link>
        ))}
      </nav>

      {enrolled === false ? (
        <Card className="text-center" title="Join the leaderboard">
          <div className="mx-auto mb-3 grid h-12 w-12 place-items-center rounded-full bg-primary-soft text-primary"><LockKeyhole className="h-6 w-6" aria-hidden="true" /></div>
          <p className="text-sm text-muted">Enrol in the course to join the leaderboard</p>
          <Link href="/unlock" className="btn-primary mt-4 min-h-11">Go to course enrolment</Link>
        </Card>
      ) : unavailable ? (
        <Card title="Leaderboard coming soon">
          <p className="text-sm text-muted">We&apos;re setting up the leaderboard. Check back soon.</p>
        </Card>
      ) : (
        <>
          {scope === "overall" && <p className="mb-3 text-sm text-muted">The school tag shows where each learner studies.</p>}
          {!rows.length ? (
            <Card title="No learners yet"><p className="text-sm text-muted">There are no learners on this board yet. Be the first to earn AI points!</p></Card>
          ) : (
            <ol className="space-y-2" aria-label={`${scope === "school" ? "My school" : "Overall"} leaderboard`}>
              {rows.map((row) => (
                <li key={`${row.rank}-${row.display_name}`} className={`flex min-h-[60px] min-w-0 items-center gap-2 rounded-xl px-3 py-3 text-sm sm:gap-3 sm:px-4 ${row.is_me ? "bg-primary-soft" : "bg-surface-2"}`}>
                  <span className="flex w-8 shrink-0 items-center gap-1 font-semibold text-muted">
                    {row.rank === 1 && <Crown className="h-4 w-4 fill-warning text-warning" aria-label="Top learner" />}
                    <span>#{row.rank}</span>
                  </span>
                  <span className="min-w-0 flex-1 truncate font-semibold">{row.is_me ? "You" : row.display_name}</span>
                  {scope === "overall" && row.school_name && <Badge><span className="max-w-24 truncate sm:max-w-40">{row.school_name}</span></Badge>}
                  <span className="shrink-0 text-right tabular-nums text-muted">{row.xp} <span className="hidden sm:inline">AI points</span><span className="sm:hidden">pts</span></span>
                </li>
              ))}
            </ol>
          )}
        </>
      )}
    </Shell>
  );
}

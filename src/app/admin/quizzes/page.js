import Shell from "@/components/shell/Shell";
import { PageTitle } from "@/components/ui";
import { getStudioCourse } from "@/lib/data";
import { adminPage } from "@/lib/supabase/server";
import QuizEditor from "./QuizEditor";

export const metadata = { title: "Quizzes · Studio · Beyond Tatva" };

export default async function QuizzesPage() {
  const { course, quizzes, questions, summary } = await adminPage(async (supabase) => {
    // Counts come ready from the database (real students only: no test or duplicate accounts), instead of
    // loading every quiz attempt into the page.
    const [course, { data: quizzes }, { data: summary }] = await Promise.all([
      getStudioCourse(),
      supabase.from("quizzes").select("id, chapter_id, title, pass_percent, xp, published"),
      supabase.rpc("admin_quiz_stats"),
    ]);
    // Answers are only readable through the Studio function, never the table.
    const questions = Object.fromEntries(await Promise.all((quizzes ?? []).map(async (q) => {
      const { data } = await supabase.rpc("studio_quiz_questions", { p_quiz: q.id });
      return [q.id, data ?? []];
    })));
    return { course, quizzes, questions, summary: summary ?? {} };
  });

  return (
    <Shell roles={["admin"]}>
      <PageTitle title="Quizzes" subtitle="One quiz per module. Students see it once the module is open to them and the quiz is published. Answers never reach the student's device. Each student gets 2 tries; open a quiz and tap Review results to see who answered what." />
      <QuizEditor modules={course.modules.map((m) => ({ id: m.id, n: m.n, title: m.title }))} quizzes={quizzes ?? []} questions={questions} stats={summary} />
    </Shell>
  );
}

import Link from "next/link";
import Shell from "@/components/shell/Shell";
import AnalyticsNav, { RangePills } from "../AnalyticsNav";
import { Card, Empty, PageTitle } from "@/components/ui";
import { requireAdmin } from "@/lib/supabase/server";
import StudentTable from "../StudentTable";

export const metadata = { title: "Students · Analytics · Beyond Tatva" };
const inactiveDateCutoff = () => new Date(Date.now() - 14 * 86_400_000).toISOString().slice(0, 10);

export default async function StudentsPage({ searchParams }) {
  const params = await searchParams;
  const days = [7, 30, 90].includes(Number(params?.days)) ? Number(params.days) : 30;
  const schoolFilter = typeof params?.school === "string" ? params.school : "";
  const schoolId = schoolFilter && schoolFilter !== "none" ? schoolFilter : null;
  const inactiveCutoff = inactiveDateCutoff();
  const { supabase } = await requireAdmin();
  const [{ data, error }, { data: schools }] = await Promise.all([
    supabase.rpc("admin_student_scores", { p_school_id: schoolId, p_days: days }),
    supabase.rpc("admin_schools"),
  ]);
  const students = (data ?? []).filter((student) => schoolFilter !== "none" || !student.school_id);
  return <Shell roles={["admin"]}>
    <PageTitle title="Student scorecards" subtitle={`Activity and progress for ${days} days. Select a student for their full learning history.`}>
      <RangePills value={days} options={[7, 30, 90]} href={(d) => `/admin/analytics/students?days=${d}${schoolFilter ? `&school=${schoolFilter}` : ""}`} />
    </PageTitle>
    <AnalyticsNav active="students" days={days} />
    {error ? <Card><Empty title="Student data unavailable" body="The student scorecards could not be loaded. Please try again." /></Card> : <Card title={`${students.length} students`}>
      <StudentTable students={students} schoolOptions={[...(schools ?? []).map(({ id, name }) => ({ id, name })), { id: "none", name: "No school" }]} initialSchool={schoolFilter} inactiveCutoff={inactiveCutoff} />
    </Card>}
  </Shell>;
}

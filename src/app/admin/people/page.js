import { School, Users } from "lucide-react";
import Link from "next/link";
import Shell from "@/components/shell/Shell";
import { Avatar, Badge, Card, Empty, SectionDot, PageTitle } from "@/components/ui";
import { adminPage } from "@/lib/supabase/server";
import { fetchAll } from "@/lib/fetch-all";
import { GrantButton, MoveAccess, NewClass, NewSchool, SignupSchoolToggle, StudentDataButtons, TeacherRevoke } from "./PeopleForms";

export const metadata = { title: "Schools and people · Admin · Beyond Tatva" };

export default async function PeoplePage() {
  // Every list is read in full (past Supabase's 1,000-row limit), side by side with the admin check.
  const { schools, signupSchools, signupSchoolsError, duplicateGroups, duplicateGroupsError, classes, people, access } = await adminPage(async (supabase) => {
    const [{ data: schools }, { data: signupSchools, error: signupSchoolsError }, { data: duplicateGroups, error: duplicateGroupsError }, { data: classes }, { data: people }, { data: access }] = await Promise.all([
      supabase.rpc("admin_schools"),
      supabase.rpc("signup_schools"),
      supabase.rpc("admin_duplicate_candidates"),
      supabase.from("classes").select("id, name, grade, school_id, teacher_id"),
      fetchAll((a, b) => supabase.from("profiles").select("id, role, full_name, grade, school_id, school_name, guardian_phone, guardian_consent_at, consent_by, teacher_terms_at, teacher_revoked_at, signed_up_by, student_phone, created_at, is_test").order("created_at", { ascending: false }).order("id").range(a, b)),
      fetchAll((a, b) => supabase.from("course_access").select("student_id, source").order("student_id").range(a, b)),
    ]);
    return { schools, signupSchools, signupSchoolsError, duplicateGroups, duplicateGroupsError, classes, people, access };
  });
  const schoolName = Object.fromEntries((schools ?? []).map((s) => [s.id, s.name]));
  const signupSchoolIds = new Set((signupSchools ?? []).map((school) => school.id));
  const teachers = (people ?? []).filter((p) => p.role === "teacher");
  const teacherName = Object.fromEntries(teachers.map((t) => [t.id, t.full_name]));
  const accessBy = Object.fromEntries((access ?? []).map((a) => [a.student_id, a.source]));
  const students = (people ?? []).filter((p) => p.role === "student");

  return (
    <Shell roles={["admin"]}>
      <PageTitle title="Schools and people" subtitle="School students join with a school code; individual students sign up without one. Teachers use the separate teacher code.">
        <Link href="/admin/people/duplicates" className="btn-secondary" title={duplicateGroupsError ? "Could not load the duplicate count" : undefined}>Duplicates ({duplicateGroupsError ? "–" : Array.isArray(duplicateGroups) ? duplicateGroups.length : 0})</Link>
      </PageTitle>

      <div className="grid gap-6 xl:grid-cols-2">
        <Card title={<><SectionDot tone="people" />Schools</>}>
          <NewSchool />
          <ul className="mt-5 divide-y divide-border">
            {(schools ?? []).map((s) => (
              <li key={s.id} className="flex flex-wrap items-center gap-3 py-3">
                <div className="min-w-0 flex-1">
                  <div className="font-semibold">{s.name}</div>
                  <div className="text-xs text-muted">{s.city ?? "–"} · {s.students} students</div>
                </div>
                <div className="ml-auto flex flex-wrap items-center justify-end gap-x-5 gap-y-2">
                  <div className="text-right text-xs">
                    <div>Student code <span className="font-mono font-semibold">{s.code}</span></div>
                    <div className="text-muted">Teacher code <span className="font-mono">{s.teacher_code}</span></div>
                  </div>
                  <SignupSchoolToggle schoolId={s.id} schoolName={s.name} initialShow={signupSchoolIds.has(s.id)} statusAvailable={!signupSchoolsError} />
                </div>
              </li>
            ))}
            {!schools?.length && <li className="py-3 text-sm text-muted">No schools yet.</li>}
          </ul>
        </Card>

        <Card title={<><SectionDot tone="people" />Classes</>}>
          {schools?.length ? <NewClass schools={schools} teachers={teachers} /> : <p className="text-sm text-muted">Add a school first.</p>}
          <ul className="mt-5 divide-y divide-border">
            {(classes ?? []).map((c) => (
              <li key={c.id} className="flex items-center gap-3 py-3 text-sm">
                <div className="flex-1"><div className="font-semibold">{c.name}</div><div className="text-xs text-muted">{schoolName[c.school_id]}</div></div>
                <span className="text-muted">{teacherName[c.teacher_id] ?? "No teacher"}</span>
              </li>
            ))}
          </ul>
        </Card>
      </div>

      <Card title={<><SectionDot tone="people" />{`Students (${students.length})`}</>} className="mt-6" pad={false}>
        {students.length === 0 ? (
          <div className="p-5"><Empty tone="people" icon={Users} title="No students yet" body="Students show up here as soon as they sign up." /></div>
        ) : (
          <div className="overflow-x-auto">
            <table className="w-full min-w-[760px] text-sm">
              <thead><tr className="border-y border-border text-left text-xs uppercase tracking-wider text-subtle">
                <th className="px-5 py-3 font-medium">Student</th><th className="px-5 py-3 font-medium">School</th><th className="px-5 py-3 font-medium">Parent</th><th className="px-5 py-3 font-medium">Access</th><th className="px-5 py-3 font-medium">Data</th>
              </tr></thead>
              <tbody>
                {students.map((s) => (
                  <tr key={s.id} className="border-b border-border last:border-0">
                    <td className="px-5 py-3"><div className="flex items-center gap-3"><Avatar tone="people" name={s.full_name} size="h-8 w-8 text-xs" /><div><Link href={`/admin/analytics/students/${s.id}`} className="font-medium hover:text-primary hover:underline">{s.full_name}</Link><div className="text-xs text-muted">Grade {s.grade}{s.is_test && <> · <Badge tone="warning">Test</Badge></>}</div></div></div></td>
                    <td className="px-5 py-3 text-muted">{schoolName[s.school_id] ?? s.school_name ?? "–"}{!s.school_id && <div className="text-xs">Individual</div>}</td>
                    <td className="px-5 py-3"><div className="text-xs text-muted">{s.guardian_phone ?? "–"}</div>{s.guardian_consent_at ? <Badge tone="success">Consent ({s.consent_by ?? "parent"})</Badge> : <Badge tone="warning">No consent</Badge>}{s.signed_up_by === "parent" && <div className="text-[11px] text-subtle">Set up by parent</div>}</td>
                    <td className="px-5 py-3">{accessBy[s.id] ? <Badge tone="success">Full · {accessBy[s.id]}</Badge> : <GrantButton studentId={s.id} name={s.full_name} />}</td>
                    <td className="px-5 py-3"><StudentDataButtons studentId={s.id} name={s.full_name} /></td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        )}
      </Card>

      <div className="mt-6">
        <Card title={<><SectionDot tone="people" />Move access between accounts</>}>
          <p className="mb-4 text-sm text-muted">If a student signed up twice, move their access (and payments) to the account they actually use.</p>
          {students.length ? <MoveAccess students={students.map((s) => ({ id: s.id, full_name: s.full_name, access: accessBy[s.id] ?? null }))} /> : <p className="text-sm text-muted">No students yet.</p>}
        </Card>
      </div>

      <Card title={<><SectionDot tone="people" />{`Teachers (${(people ?? []).filter((p) => p.role === "teacher").length})`}</>} className="mt-6">
        <ul className="grid gap-2 sm:grid-cols-2 lg:grid-cols-3">
          {(people ?? []).filter((p) => p.role === "teacher").map((p) => (
            <li key={p.id} className="flex items-center gap-3 rounded-xl border border-border p-3">
              <Avatar tone="people" name={p.full_name} size="h-8 w-8 text-xs" />
              <div className="min-w-0 flex-1 truncate text-sm font-medium">{p.full_name}</div>
              {p.teacher_revoked_at ? <Badge tone="danger">Revoked</Badge> : p.teacher_terms_at ? <Badge tone="success">Terms accepted</Badge> : <Badge tone="warning">Terms pending</Badge>}
              <TeacherRevoke teacherId={p.id} name={p.full_name} revoked={Boolean(p.teacher_revoked_at)} />
            </li>
          ))}
        </ul>
        {!people?.some((p) => p.role === "teacher") && <p className="text-sm text-muted"><School className="mr-1 inline h-4 w-4" />None yet.</p>}
      </Card>
    </Shell>
  );
}

"use client";

import { useActionState, useState } from "react";
import { Pencil } from "lucide-react";
import { editLead } from "@/app/admin/actions";

const norm = (v) => String(v ?? "").trim().toLowerCase();

// Studio → lead page: fix the details and move a child who was put under the wrong school.
// accountSchool: the linked student account's school (id + name), so a mismatch is shown.
export default function EditLead({ lead, schools, accountSchool }) {
  const [open, setOpen] = useState(false);
  const [state, action, pending] = useActionState(editLead, null);
  const match = schools.find((s) => norm(s.name) === norm(lead.school_name));
  const [pick, setPick] = useState(match?.id ?? (lead.school_name ? "other" : ""));
  const mismatch = lead.student_id && accountSchool && norm(accountSchool.name) !== norm(lead.school_name);
  return (
    <div>
      {mismatch && <p className="mb-2 text-sm text-warning">School mismatch: the lead says “{lead.school_name || "no school"}”, the student account says “{accountSchool.name || "no school"}”.</p>}
      <button type="button" onClick={() => setOpen(!open)} className="btn-secondary min-h-11"><Pencil size={16} /> {open ? "Close" : "Edit details / move school"}</button>
      {open && (
        <form action={action} className="mt-3 grid gap-3 sm:grid-cols-2">
          <input type="hidden" name="id" value={lead.id} />
          <label><span className="label">Student name</span><input name="student_name" defaultValue={lead.student_name ?? ""} maxLength={80} className="input" /></label>
          <label><span className="label">Parent name</span><input name="parent_name" defaultValue={lead.parent_name ?? ""} maxLength={80} className="input" /></label>
          <label><span className="label">Class</span><select name="grade" defaultValue={lead.grade ?? ""} className="input">
            <option value="">Not given</option>{Array.from({ length: 12 }, (_, i) => i + 1).map((g) => <option key={g} value={g}>{g}</option>)}</select></label>
          <label><span className="label">Section</span><input name="section" defaultValue={lead.section ?? ""} maxLength={10} className="input" /></label>
          <label className="sm:col-span-2"><span className="label">School</span>
            <select name="school" value={pick} onChange={(e) => setPick(e.target.value)} className="input">
              <option value="">No school</option>
              {schools.map((s) => <option key={s.id} value={s.id}>{s.name}</option>)}
              <option value="other">Other (type the name)</option>
            </select></label>
          {pick === "other" && <label className="sm:col-span-2"><span className="label">School name</span>
            <input name="school_name" required defaultValue={match ? "" : lead.school_name ?? ""} maxLength={120} className="input" /></label>}
          {lead.student_id && <label className="flex items-start gap-2 text-sm sm:col-span-2">
            <input type="checkbox" name="move" defaultChecked className="mt-1" />
            <span>Also move the student account (school, class 8–10). They leave any class at the old school, so its teachers no longer see them.</span></label>}
          <div className="flex flex-wrap items-center gap-3 sm:col-span-2">
            <button disabled={pending} className="btn-primary min-h-11">{pending ? "Saving…" : "Save"}</button>
            {state && <span role="status" className={`text-sm ${state.ok ? "text-muted" : "text-danger"}`}>{state.ok ? state.message : state.error}</span>}
          </div>
        </form>
      )}
    </div>
  );
}

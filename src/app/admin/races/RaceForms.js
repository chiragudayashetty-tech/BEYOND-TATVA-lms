"use client";

import { useActionState, useEffect } from "react";
import { useRouter } from "next/navigation";
import { CircleCheck, Flag, Square } from "lucide-react";
import { endRace, setSchoolBatch, setSchoolModuleWeek, setSchoolSignup, startRace } from "../actions";
import { ActionButton } from "../StudioAction";

const LENGTHS = [[24, "24 hours"], [48, "48 hours"], [72, "3 days"], [168, "1 week"]];

export function StartRaceForm({ schools }) {
  const [state, action, pending] = useActionState(startRace, null);
  return (
    <form action={action} className="grid gap-3 sm:grid-cols-2">
      <label className="sm:col-span-2"><span className="label">School</span>
        <select name="school" className="input" required defaultValue="">
          <option value="" disabled>Pick the school you just visited</option>
          {schools.map((s) => <option key={s.id} value={s.id}>{s.name}{s.city ? `, ${s.city}` : ""} · {s.students} students</option>)}
        </select>
      </label>
      <label><span className="label">Starts</span><input name="start" type="datetime-local" className="input" />
        <span className="mt-1 block text-xs text-muted">Leave empty to start now (IST).</span></label>
      <label><span className="label">Runs for</span>
        <select name="hours" className="input" defaultValue="48">{LENGTHS.map(([h, l]) => <option key={h} value={h}>{l}</option>)}</select>
      </label>
      <fieldset className="sm:col-span-2"><legend className="label">Classes in the race</legend>
        <div className="flex flex-wrap gap-2">
          {[8, 9, 10].map((g) => (
            <label key={g} className="flex min-h-11 cursor-pointer items-center gap-2 rounded-xl border border-border px-4 text-sm has-[:checked]:border-primary has-[:checked]:bg-primary/10">
              <input type="checkbox" name="grades" value={g} defaultChecked={g !== 10} className="h-4 w-4" /> Class {g}
            </label>
          ))}
        </div>
        <span className="mt-1 block text-xs text-muted">Only these classes are counted and see the race.</span>
      </fieldset>
      <div className="flex flex-wrap items-center gap-3 sm:col-span-2">
        <button className="btn-primary" disabled={pending}><Flag className="h-4 w-4" /> {pending ? "Starting…" : "Start race"}</button>
        {state?.ok && <span className="inline-flex items-center gap-1 text-sm text-success"><CircleCheck className="h-4 w-4" /> Race is set. Students of that school see it on their Course page.</span>}
        {state && !state.ok && <span role="alert" className="text-sm text-danger">{state.error}</span>}
      </div>
      <p className="text-xs text-muted sm:col-span-2">Starting a race at a school that already has one replaces it. Students only see class names, never counts or other students.</p>
    </form>
  );
}

export function EndRaceButton({ schoolId, live }) {
  return (
    <ActionButton action={endRace} args={[schoolId]} busy="Ending…" hideSuccess
      confirm={live ? "End this race now? Students see the final result for 3 days." : "Remove this race?"}>
      <Square className="h-4 w-4" /> {live ? "End now" : "Remove"}
    </ActionButton>
  );
}

// Module 1 opens at this date and time for the whole school; then one module every 7 days.
export function SchoolBatchRow({ school }) {
  const [state, action, pending] = useActionState(setSchoolBatch, null);
  const value = school.batch_start
    ? new Date(new Date(school.batch_start).getTime() + 330 * 60000).toISOString().slice(0, 16) // UTC → IST wall time
    : "";
  return (
    <form action={action} className="flex flex-wrap items-end gap-3 px-5 py-4">
      <input type="hidden" name="school" value={school.id} />
      <div className="min-w-40 flex-1">
        <p className="font-medium">{school.name}</p>
        <p className="text-xs text-muted">{school.students} students · {school.batch_start ? "own batch" : "no school batch (weekly batches by join date)"}</p>
      </div>
      <label className="w-full sm:w-auto"><span className="sr-only">Module 1 opens (IST)</span>
        <input name="start" type="datetime-local" defaultValue={value} className="input" /></label>
      <button className="btn-secondary" disabled={pending}>{pending ? "Saving…" : "Save"}</button>
      {state?.ok && <span className="inline-flex items-center gap-1 text-sm text-success"><CircleCheck className="h-4 w-4" /> Saved</span>}
      {state && !state.ok && <span role="alert" className="text-sm text-danger">{state.error}</span>}
    </form>
  );
}

// Sign-up list: tick to show the school when a student signs up; Place 1 = top of the list.
export function SchoolSignupRow({ school }) {
  const [state, action, pending] = useActionState(setSchoolSignup, null);
  return (
    <form action={action} className="flex flex-wrap items-center gap-3 px-5 py-3">
      <input type="hidden" name="school" value={school.id} />
      <p className="min-w-40 flex-1 font-medium">{school.name}</p>
      <label className="flex min-h-11 items-center gap-2 text-sm"><input type="checkbox" name="show" defaultChecked={school.show_at_signup} className="h-4 w-4" /> Show at sign-up</label>
      <label className="flex items-center gap-2 text-sm">Place
        <input name="order" type="number" min="0" max="999" inputMode="numeric" defaultValue={school.signup_order ?? ""} placeholder="A–Z" className="input w-20" /></label>
      <button className="btn-secondary" disabled={pending}>{pending ? "Saving…" : "Save"}</button>
      {state?.ok && <span className="inline-flex items-center gap-1 text-sm text-success"><CircleCheck className="h-4 w-4" /> Saved</span>}
      {state && !state.ok && <span role="alert" className="text-sm text-danger">{state.error}</span>}
    </form>
  );
}

// One paid module in a school batch: which week it opens (empty = the course default week).
export function SchoolModuleWeek({ schoolId, module, week }) {
  const [state, action, pending] = useActionState(setSchoolModuleWeek, null);
  return (
    <form action={action} className="flex flex-wrap items-center gap-2 py-2">
      <input type="hidden" name="school" value={schoolId} />
      <input type="hidden" name="chapter" value={module.id} />
      <span className="min-w-40 flex-1 text-sm">{module.title} <span className="text-muted">(default week {module.week})</span></span>
      <label className="flex items-center gap-2 text-sm">Week
        <select name="week" defaultValue={week ?? ""} className="input w-24">
          <option value="">Default</option>
          {[1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12].map((w) => <option key={w} value={w}>{w}</option>)}
        </select></label>
      <button className="btn-secondary" disabled={pending}>{pending ? "Saving…" : "Save"}</button>
      {state?.ok && <CircleCheck className="h-4 w-4 text-success" aria-label="Saved" />}
      {state && !state.ok && <span role="alert" className="text-sm text-danger">{state.error}</span>}
    </form>
  );
}

// Re-reads the page every 30 s while a race is live, so the results stay current.
export function LiveRefresh() {
  const router = useRouter();
  useEffect(() => {
    const id = setInterval(() => { if (document.visibilityState === "visible") router.refresh(); }, 30000);
    return () => clearInterval(id);
  }, [router]);
  return null;
}

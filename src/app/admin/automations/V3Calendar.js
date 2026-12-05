"use client";

import { useState, useTransition } from "react";
import { useRouter } from "next/navigation";
import { Badge, Card, Empty } from "@/components/ui";
import { createClient } from "@/lib/supabase/client";

const KIND_LABELS = { doubt_session: "Doubt session", offer: "School offer", content_release: "Content release", custom: "Custom event" };
const dateTime = (value) => new Date(value).toLocaleString("en-IN", { timeZone: "Asia/Kolkata", dateStyle: "medium", timeStyle: "short" });

function istToInput(value) {
  if (!value) return "";
  const parts = new Intl.DateTimeFormat("en-CA", { timeZone: "Asia/Kolkata", year: "numeric", month: "2-digit", day: "2-digit", hour: "2-digit", minute: "2-digit", hourCycle: "h23" }).formatToParts(new Date(value));
  const part = (type) => parts.find((item) => item.type === type)?.value;
  return `${part("year")}-${part("month")}-${part("day")}T${part("hour")}:${part("minute")}`;
}

const inputToIst = (value) => value ? `${value}:00+05:30` : "";

function CalendarEditor({ entry, schools, close, onSaved }) {
  const [draft, setDraft] = useState({
    id: entry?.id || "", kind: entry?.kind || "doubt_session", title: entry?.title || "",
    starts_at: istToInput(entry?.starts_at), ends_at: istToInput(entry?.ends_at),
    school_id: entry?.school_id || "", batch: entry?.batch ?? "", notes: entry?.notes || "",
  });
  const [notice, setNotice] = useState("");
  const [pending, start] = useTransition();
  const router = useRouter();
  const set = (key, value) => setDraft((current) => ({ ...current, [key]: value }));

  function save(event) {
    event.preventDefault();
    if (draft.kind === "offer" && !draft.school_id) return setNotice("Choose a school for an offer.");
    if (draft.ends_at && draft.ends_at < draft.starts_at) return setNotice("The end time must be after the start time.");
    if (entry && (draft.starts_at !== istToInput(entry.starts_at) || draft.school_id !== (entry.school_id || "")) &&
      !window.confirm("Moving this date or school will cancel messages still queued for the old event. Save the change?")) return;

    start(async () => {
      setNotice("");
      const p = {
        kind: draft.kind, title: draft.title, starts_at: inputToIst(draft.starts_at),
        ends_at: inputToIst(draft.ends_at), school_id: draft.school_id,
        batch: String(draft.batch), notes: draft.notes,
      };
      if (draft.id) p.id = draft.id;
      try {
        const { error } = await createClient().rpc("admin_wa_calendar_save", { p });
        if (error) { setNotice(error.message); return; }
        setNotice("Calendar entry saved.");
        router.refresh();
        onSaved();
      } catch (error) { setNotice(error?.message || "Could not save this calendar entry."); }
    });
  }

  return <Card title={draft.id ? "Edit calendar event" : "Add to the calendar"} className="border-primary/30">
    <form className="space-y-4" onSubmit={save}>
      <label className="label">What is it?<select className="input" value={draft.kind} onChange={(event) => set("kind", event.target.value)}>
        {Object.entries(KIND_LABELS).map(([kind, label]) => <option key={kind} value={kind}>{label}</option>)}
      </select></label>
      <label className="label">Title<input className="input" required minLength="1" maxLength="100" value={draft.title} onChange={(event) => set("title", event.target.value)} /></label>
      <label className="label">Starts (India time)<input className="input" type="datetime-local" required value={draft.starts_at} onChange={(event) => set("starts_at", event.target.value)} /></label>
      <label className="label">Ends (optional)<input className="input" type="datetime-local" value={draft.ends_at} onChange={(event) => set("ends_at", event.target.value)} /></label>
      <label className="label">School (optional){draft.kind === "offer" && <span className="text-danger"> *</span>}<select className="input" required={draft.kind === "offer"} value={draft.school_id} onChange={(event) => set("school_id", event.target.value)}><option value="">Everyone</option>{schools.map((school) => <option key={school.id} value={school.id}>{school.name}</option>)}</select></label>
      <label className="label">Batch reference (optional)<input className="input" type="number" min="1" max="999" value={draft.batch} onChange={(event) => set("batch", event.target.value)} /></label>
      <label className="label">Notes (optional)<textarea className="input min-h-20" maxLength="500" value={draft.notes} onChange={(event) => set("notes", event.target.value)} /></label>
      {draft.kind === "offer" && <p className="text-sm text-muted">Saving an offer sets this school&apos;s offer end date. Matching rules can send reminders before the offer ends.</p>}
      {entry && <p className="rounded-lg bg-warning-soft p-3 text-sm text-warning">Changing the date or school cancels reminders still queued for the old event.</p>}
      <p role="status" className="text-sm">{notice}</p>
      <div className="flex flex-wrap gap-2"><button className="btn-primary min-h-11" disabled={pending}>{pending ? "Saving…" : "Save event"}</button><button type="button" className="btn-secondary min-h-11" disabled={pending} onClick={close}>Cancel</button></div>
    </form>
  </Card>;
}

export default function V3Calendar({ entries = [], schools = [] }) {
  const [editing, setEditing] = useState(null);
  const [notice, setNotice] = useState("");
  const [pending, start] = useTransition();
  const router = useRouter();

  function remove(entry) {
    if (!window.confirm(`Delete “${entry.title}”? Any reminders still queued for this event will be cancelled.`)) return;
    start(async () => {
      setNotice("");
      try {
        const { error } = await createClient().rpc("admin_wa_calendar_delete", { p_id: entry.id });
        setNotice(error?.message || "Calendar event deleted; queued reminders were cancelled.");
        if (!error) router.refresh();
      } catch (error) { setNotice(error?.message || "Could not delete this event."); }
    });
  }

  return <div className="space-y-4">
    <Card title="WhatsApp calendar" action={<button className="btn-primary min-h-11" type="button" onClick={() => setEditing({})}>Add event</button>}>
      <p className="mb-4 text-sm text-muted">Plan doubt sessions, school offers, content releases, and other dates. Rules can send messages before or after supported events.</p>
      {entries.length === 0 ? <Empty title="No events in this date range" body="Add a date to make it available to WhatsApp rules." /> : <ul className="divide-y divide-border">
        {entries.map((entry) => <li key={entry.id} className="space-y-2 py-4 first:pt-0 last:pb-0">
          <div className="flex flex-wrap items-center gap-2"><span className="font-semibold">{entry.title}</span><Badge>{KIND_LABELS[entry.kind] || entry.kind}</Badge></div>
          <p className="text-sm">{dateTime(entry.starts_at)}{entry.ends_at ? ` – ${dateTime(entry.ends_at)}` : ""}</p>
          <p className="text-sm text-muted">{[entry.school || "Everyone", entry.batch && `Batch ${entry.batch}`, `${entry.queued ?? 0} queued`, `${entry.sent ?? 0} sent`].filter(Boolean).join(" · ")}</p>
          {entry.notes && <p className="whitespace-pre-wrap text-sm text-muted">{entry.notes}</p>}
          <div className="flex flex-wrap gap-2"><button type="button" className="btn-secondary min-h-11" onClick={() => setEditing(entry)}>Edit</button><button type="button" className="btn-secondary min-h-11 text-danger" disabled={pending} onClick={() => remove(entry)}>Delete</button></div>
        </li>)}
      </ul>}
      {notice && <p role="status" className="mt-3 text-sm">{notice}</p>}
      <p className="mt-4 text-xs text-muted">Showing events from 7 days ago through the next 60 days. Moving or deleting an event cancels reminders still queued for its old date.</p>
    </Card>
    {editing && <CalendarEditor key={editing.id || "new-event"} entry={editing.id ? editing : null} schools={schools} close={() => setEditing(null)} onSaved={() => setEditing(null)} />}
  </div>;
}

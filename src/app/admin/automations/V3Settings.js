"use client";

import { useState, useTransition } from "react";
import { useRouter } from "next/navigation";
import { Card } from "@/components/ui";
import { createClient } from "@/lib/supabase/client";
import { markOptedOut } from "./actions";

const WEEKDAYS = [[1, "Monday"], [2, "Tuesday"], [3, "Wednesday"], [4, "Thursday"], [5, "Friday"], [6, "Saturday"], [7, "Sunday"]];

function istToInput(value) {
  if (!value) return "";
  const parts = new Intl.DateTimeFormat("en-CA", { timeZone: "Asia/Kolkata", year: "numeric", month: "2-digit", day: "2-digit", hour: "2-digit", minute: "2-digit", hourCycle: "h23" }).formatToParts(new Date(value));
  const part = (type) => parts.find((item) => item.type === type)?.value;
  return `${part("year")}-${part("month")}-${part("day")}T${part("hour")}:${part("minute")}`;
}

function inputToIst(value) {
  return value ? `${value}:00+05:30` : "";
}

function SettingsForm({ settings }) {
  const [draft, setDraft] = useState({
    marketing_cap: settings?.marketing_cap ?? 1,
    utility_cap: settings?.utility_cap ?? 2,
    weekly_cap: settings?.weekly_cap ?? 7,
    new_rule_cap: settings?.new_rule_cap ?? 20,
    school_from: String(settings?.school_from || "08:30").slice(0, 5),
    school_to: String(settings?.school_to || "15:30").slice(0, 5),
    school_days: (settings?.school_days || [1, 2, 3, 4, 5, 6]).map(Number),
    workshop_status: settings?.workshop_status || "workshop done",
    callback_status: settings?.callback_status || "call back|callback",
  });
  const [notice, setNotice] = useState("");
  const [pending, start] = useTransition();
  const router = useRouter();
  const set = (key, value) => setDraft((current) => ({ ...current, [key]: value }));
  const toggleDay = (day) => set("school_days", draft.school_days.includes(day) ? draft.school_days.filter((value) => value !== day) : [...draft.school_days, day].sort());

  function save(event) {
    event.preventDefault();
    if (draft.school_to <= draft.school_from) return setNotice("School hours must end after they start.");
    if (draft.school_days.length === 0) return setNotice("Choose at least one school day.");
    start(async () => {
      setNotice("");
      const { error } = await createClient().rpc("admin_wa_v3_settings", { p: {
        marketing_cap: Number(draft.marketing_cap), utility_cap: Number(draft.utility_cap), weekly_cap: Number(draft.weekly_cap), new_rule_cap: Number(draft.new_rule_cap),
        school_from: draft.school_from, school_to: draft.school_to, school_days: draft.school_days,
        workshop_status: draft.workshop_status, callback_status: draft.callback_status,
      } });
      setNotice(error?.message || "WhatsApp settings saved.");
      if (!error) router.refresh();
    });
  }

  return <Card title="Sending rules">
    <p className="mb-4 text-sm text-muted">Limits apply per phone number each India-time day. Messages over a daily limit wait until the next day. Student numbers wait until school is over.</p>
    <form className="space-y-4" onSubmit={save}>
      <div className="grid gap-3 sm:grid-cols-2">
        <label className="label">Marketing messages per number each day<input className="input" type="number" min="0" max="10" required value={draft.marketing_cap} onChange={(event) => set("marketing_cap", event.target.value)} /></label>
        <label className="label">Utility messages per number each day<input className="input" type="number" min="0" max="10" required value={draft.utility_cap} onChange={(event) => set("utility_cap", event.target.value)} /></label>
        <label className="label">Weekly limit per number<input className="input" type="number" min="1" max="20" required value={draft.weekly_cap} onChange={(event) => set("weekly_cap", event.target.value)} /></label>
        <label className="label">New rule safety limit<input className="input" type="number" min="0" max="10000" required value={draft.new_rule_cap} onChange={(event) => set("new_rule_cap", event.target.value)} />
          <span className="mt-1 block text-xs font-normal text-muted">A rule switched on in the last 24 hours sends to at most this many people. 0 turns it off.</span></label>
        <label className="label">School hours start (India time)<input className="input" type="time" required value={draft.school_from} onChange={(event) => set("school_from", event.target.value)} /></label>
        <label className="label">School hours end (India time)<input className="input" type="time" required value={draft.school_to} onChange={(event) => set("school_to", event.target.value)} /></label>
      </div>
      <fieldset className="space-y-2"><legend className="label">School days</legend><div className="grid grid-cols-2 gap-2 sm:grid-cols-4">{WEEKDAYS.map(([day, name]) => <label key={day} className="flex min-h-11 items-center gap-2 rounded-lg border border-border px-3"><input type="checkbox" checked={draft.school_days.includes(day)} onChange={() => toggleDay(day)} />{name}</label>)}</div></fieldset>
      <div className="grid gap-3 sm:grid-cols-2">
        <label className="label">Workshop-completed status pattern<input className="input" required minLength="3" maxLength="60" value={draft.workshop_status} onChange={(event) => set("workshop_status", event.target.value)} /></label>
        <label className="label">Callback status pattern<input className="input" required minLength="3" maxLength="60" value={draft.callback_status} onChange={(event) => set("callback_status", event.target.value)} /></label>
      </div>
      <div className="flex flex-wrap items-center gap-3"><button className="btn-primary min-h-11" disabled={pending}>{pending ? "Saving…" : "Save sending rules"}</button><p role="status" className="text-sm">{notice}</p></div>
    </form>
  </Card>;
}

function SchoolSettingsForm({ school }) {
  const [draft, setDraft] = useState({
    price_inr: school.price_inr ?? "",
    offer_ends_at: istToInput(school.offer_ends_at),
    school_from: String(school.school_from || "").slice(0, 5),
    school_to: String(school.school_to || "").slice(0, 5),
  });
  const [notice, setNotice] = useState("");
  const [pending, start] = useTransition();
  const router = useRouter();
  const set = (key, value) => setDraft((current) => ({ ...current, [key]: value }));

  function save(event) {
    event.preventDefault();
    if ((draft.school_from && !draft.school_to) || (!draft.school_from && draft.school_to)) return setNotice("Set both school-hour times, or clear both to use the default.");
    if (draft.school_from && draft.school_to <= draft.school_from) return setNotice("School hours must end after they start.");
    start(async () => {
      setNotice("");
      const { error } = await createClient().rpc("admin_wa_school", { p_school: school.id, p: {
        price_inr: String(draft.price_inr), offer_ends_at: inputToIst(draft.offer_ends_at),
        school_from: draft.school_from, school_to: draft.school_to,
      } });
      setNotice(error?.message || "School messaging settings saved.");
      if (!error) router.refresh();
    });
  }

  return <form className="mt-4 space-y-4 rounded-xl border border-border p-4" onSubmit={save}>
    <p className="text-sm text-muted">Leave school hours blank to use the global school hours.</p>
    <p className="text-sm text-muted">Changing the offer end date also updates the offer-expiry event used by automation rules.</p>
    <div className="grid gap-3 sm:grid-cols-2">
      <label className="label">School price for WhatsApp rules (₹)<input className="input" type="number" min="1" max="100000" value={draft.price_inr} onChange={(event) => set("price_inr", event.target.value)} placeholder="No school price set" /></label>
      <p className="-mt-2 text-xs text-muted">Used by WhatsApp rule conditions. This does not change the checkout price.</p>
      <label className="label">Offer ends (India time)<input className="input" type="datetime-local" value={draft.offer_ends_at} onChange={(event) => set("offer_ends_at", event.target.value)} /></label>
      <label className="label">School hours start<input className="input" type="time" value={draft.school_from} onChange={(event) => set("school_from", event.target.value)} /></label>
      <label className="label">School hours end<input className="input" type="time" value={draft.school_to} onChange={(event) => set("school_to", event.target.value)} /></label>
    </div>
    <div className="flex flex-wrap items-center gap-3"><button className="btn-secondary min-h-11" disabled={pending}>{pending ? "Saving…" : "Save school settings"}</button><p role="status" className="text-sm">{notice}</p></div>
  </form>;
}

function SchoolSettings({ schools = [] }) {
  const [schoolId, setSchoolId] = useState(schools[0]?.id || "");
  const school = schools.find((item) => item.id === schoolId);
  return <Card title="School settings">
    <p className="text-sm text-muted">Set a school-specific price, offer end, or school-hour window.</p>
    {schools.length === 0 ? <p className="mt-3 text-sm">No schools are available.</p> : <>
      <label className="label mt-3">School<select className="input" value={schoolId} onChange={(event) => setSchoolId(event.target.value)}>{schools.map((item) => <option key={item.id} value={item.id}>{item.name}</option>)}</select></label>
      {school && <SchoolSettingsForm key={school.id} school={school} />}
    </>}
  </Card>;
}

// No WhatsApp webhooks: when a family asks to stop, an admin records it here. Waiting messages to the number are
// cancelled and no rule sends to it again.
function OptOutForm() {
  const [phone, setPhone] = useState("");
  const [notice, setNotice] = useState("");
  const [pending, start] = useTransition();
  function submit(event) {
    event.preventDefault();
    if (!window.confirm(`Stop all WhatsApp messages to ${phone}? This cannot be undone here.`)) return;
    start(async () => {
      const result = await markOptedOut(phone);
      setNotice(result.ok ? `${result.phone} is opted out. Waiting messages were cancelled.` : result.error);
      if (result.ok) setPhone("");
    });
  }
  return <Card title="Mark as opted out">
    <form className="grid gap-3" onSubmit={submit}>
      <p className="text-sm text-muted">Use this when a parent or student asks us to stop messaging them on WhatsApp.</p>
      <label className="label">Phone number<input className="input" required inputMode="tel" placeholder="98765 43210" value={phone} onChange={(event) => setPhone(event.target.value)} /></label>
      <div className="flex flex-wrap items-center gap-3"><button className="btn-secondary min-h-11" disabled={pending}>{pending ? "Saving…" : "Mark as opted out"}</button><p role="status" className="text-sm">{notice}</p></div>
    </form>
  </Card>;
}

export default function V3Settings({ settings, schools }) {
  return <div className="space-y-4"><SettingsForm settings={settings} /><OptOutForm /><SchoolSettings schools={schools} /></div>;
}

"use client";

import { useEffect, useState, useTransition } from "react";
import Link from "next/link";
import { createClient } from "@/lib/supabase/client";
import { Badge, Card } from "@/components/ui";
import { RuleContext } from "./RuleContext";
import V3ConditionBuilder from "./V3ConditionBuilder";

const WEEKDAYS = [[1, "Mon"], [2, "Tue"], [3, "Wed"], [4, "Thu"], [5, "Fri"], [6, "Sat"], [7, "Sun"]];
// Events that have a date in the future (offer ends, calendar entries): the only ones "before" timing can use.
const BEFORE_KINDS = ["offer_expiry", "doubt_session", "calendar_event", "content_released"];
const CLOCK_MODES = ["daily", "weekly", "monthly", "check"];

// Drops empty groups and unfinished rows; refuses a condition with no value. The server rejects empty groups.
function cleanTree(node, fields) {
  if (!node || typeof node !== "object") return null;
  const key = Array.isArray(node.any) ? "any" : Array.isArray(node.all) ? "all" : null;
  if (key) {
    const children = node[key].map((child) => cleanTree(child, fields)).filter(Boolean);
    return children.length ? { [key]: children } : null;
  }
  if (!node.field) return null;
  const empty = (v) => v === "" || v === undefined || v === null || (typeof v === "number" && Number.isNaN(v));
  const needsValue = !["empty", "not_empty"].includes(node.op);
  if (needsValue && (node.op === "between" ? !Array.isArray(node.value) || node.value.some(empty) : empty(node.value))) {
    throw new Error(`Fill in a value for "${fields.find((f) => f.key === node.field)?.label || node.field}" or remove that condition.`);
  }
  const leaf = { ...node };
  if (!needsValue) delete leaf.value;
  if (node.op === "between") leaf.value = node.value.map(Number);
  else if (needsValue && ["event_module", "current_module"].includes(node.field)) leaf.value = Number(node.value);
  return leaf;
}

function istToInput(value) {
  if (!value) return "";
  const parts = new Intl.DateTimeFormat("en-CA", { timeZone: "Asia/Kolkata", year: "numeric", month: "2-digit", day: "2-digit", hour: "2-digit", minute: "2-digit", hourCycle: "h23" }).formatToParts(new Date(value));
  const get = (type) => parts.find((part) => part.type === type)?.value;
  return `${get("year")}-${get("month")}-${get("day")}T${get("hour")}:${get("minute")}`;
}

function inputToIst(value) {
  return value ? `${value}:00+05:30` : "";
}

function templateGroups(templates) {
  const groups = new Map();
  templates.forEach((template) => {
    const id = template.group_key ? `group:${template.group_key}` : `template:${template.key}`;
    const row = groups.get(id) || { id, group: template.group_key, items: [] };
    row.items.push(template);
    groups.set(id, row);
  });
  return [...groups.values()].map((row) => {
    const english = row.items.find((item) => item.language === "en") || row.items[0];
    const kannada = row.items.find((item) => item.language === "kn");
    const ready = row.items.some((item) => item.active);
    const label = `${english.title}${kannada ? ` + ${kannada.title}` : ` (${english.language === "kn" ? "Kannada" : "English"} only)`}`;
    return { ...row, key: english.key, ready, label: ready ? label : `${label} · not ready` };
  }).sort((a, b) => Number(b.ready) - Number(a.ready) || a.label.localeCompare(b.label));
}

function initialDraft(rule, catalog) {
  return {
    key: rule?.key || "", title: rule?.title || "", description: rule?.description || "",
    event_kind: rule?.event_kind || "", event_params: rule?.event_params || {},
    timing: rule?.timing || { mode: rule?.event_kind ? "after" : "daily" },
    segment_id: rule?.segment_id || "", cond_tree: rule?.cond_tree || {}, stop_tree: rule?.stop_tree || {},
    recipient: rule?.recipient || "student", template_key: rule?.template_key || "",
    frequency: rule?.frequency || catalog.frequencies?.[0] || "once_per_event", max_sends: rule?.max_sends ?? "",
    min_gap_minutes: rule?.min_gap_minutes ?? 0, at_time: rule?.at_time ? String(rule.at_time).slice(0, 5) : "18:00",
    days: (rule?.days || []).map(Number), priority: rule?.priority ?? 0, purpose: rule?.purpose || "learning",
    expiry_hours: rule?.expiry_hours ?? 24, include_past: Boolean(rule?.include_past), media_url: rule?.media_url || "",
    mode: rule?.mode || "off", dedupe_group: rule?.dedupe_group || "", module_source: rule?.module_source || "",
  };
}

function timingName(timing) {
  return (timing?.mode || "daily").replaceAll("_", " ");
}

export default function V3RuleEditor({ rule, catalog, segments, onClose, onSaved }) {
  const [draft, setDraft] = useState(() => initialDraft(rule, catalog));
  const [notice, setNotice] = useState("");
  const [preview, setPreview] = useState(null);
  const [samples, setSamples] = useState([]);
  const [pending, startTransition] = useTransition();
  const [stale, setStale] = useState(false);
  const [groupPreview, setGroupPreview] = useState(null);
  const groupedTemplates = templateGroups(catalog.templates || []);
  const timingMode = draft.timing.mode || (draft.event_kind ? "after" : "daily");
  const selectedEvent = catalog.events?.find((event) => event.kind === draft.event_kind);
  const timingChoices = catalog.timings || [];
  const events = (catalog.events || []).filter((event) => timingMode !== "before" || BEFORE_KINDS.includes(event.kind));

  const set = (key, value) => { setDraft((current) => ({ ...current, [key]: value })); if (key !== "key" && key !== "mode") setStale(true); };
  const setTiming = (key, value) => setDraft((current) => ({ ...current, timing: { ...current.timing, [key]: value } }));
  const setEventParam = (key, value) => setDraft((current) => ({ ...current, event_params: { ...current.event_params, [key]: value } }));
  const toggleDay = (day) => set("days", draft.days.includes(day) ? draft.days.filter((value) => value !== day) : [...draft.days, day].sort());

  async function loadPreview(key) {
    const supabase = createClient();
    const [previewResult, sampleResult] = await Promise.all([
      supabase.rpc("wa_v3_preview", { p_key: key }),
      supabase.rpc("wa_v3_sample", { p_key: key, p_limit: 5 }),
    ]);
    if (previewResult.error) throw previewResult.error;
    if (sampleResult.error) throw sampleResult.error;
    setPreview(previewResult.data);
    setSamples(sampleResult.data || []);
    setStale(false);
  }

  // An existing rule shows who it reaches as soon as it opens.
  useEffect(() => {
    if (!rule?.key) return;
    let live = true;
    const supabase = createClient();
    Promise.all([supabase.rpc("wa_v3_preview", { p_key: rule.key }), supabase.rpc("wa_v3_sample", { p_key: rule.key, p_limit: 5 })])
      .then(([p, s]) => {
        if (!live) return;
        if (p.error || s.error) { setNotice((p.error || s.error).message); return; }
        setPreview(p.data); setSamples(s.data || []);
      });
    return () => { live = false; };
  }, [rule?.key]);

  function submit(event) {
    event.preventDefault();
    if (timingMode === "before" && !BEFORE_KINDS.includes(draft.event_kind)) {
      setNotice("Choose a scheduled event (offer end or a calendar entry) for a before-event rule."); return;
    }
    if (timingMode === "weekly" && draft.days.length === 0) { setNotice("Choose at least one weekday."); return; }
    if (draft.frequency === "once_per_module" && !draft.module_source) { setNotice("Once per module: choose which module the message is about."); return; }
    let cond_tree, stop_tree;
    try { cond_tree = cleanTree(draft.cond_tree, catalog.fields || []) || {}; stop_tree = cleanTree(draft.stop_tree, catalog.fields || []) || {}; }
    catch (error) { setNotice(error.message); return; }
    if (draft.mode === "on" && !window.confirm("Switch this rule On after saving? It may message real students and parents.")) return;
    startTransition(async () => {
      setNotice("");
      const p = {
        title: draft.title, description: draft.description, event_kind: ["after", "before"].includes(timingMode) ? draft.event_kind : "",
        event_params: draft.event_params, timing: { ...draft.timing, mode: timingMode },
        segment_id: draft.segment_id, cond_tree, stop_tree,
        recipient: draft.recipient, template_key: draft.template_key, frequency: draft.frequency,
        max_sends: String(draft.max_sends), min_gap_minutes: Number(draft.min_gap_minutes) || 0,
        at_time: CLOCK_MODES.includes(timingMode) ? draft.at_time : "", days: draft.days, priority: Number(draft.priority) || 0,
        purpose: draft.purpose, expiry_hours: Number(draft.expiry_hours) || 24,
        include_past: draft.include_past, media_url: draft.media_url,
        dedupe_group: draft.dedupe_group.trim(), module_source: draft.module_source,
      };
      if (draft.key) p.key = draft.key;
      try {
        const supabase = createClient();
        const { data: key, error } = await supabase.rpc("admin_wa_v3_save", { p });
        if (error) { setNotice(error.message); return; }
        if (draft.mode !== (rule?.mode || "off")) {
          const { error: modeError } = await supabase.rpc("admin_wa_v3_set_mode", { p_key: key, p_mode: draft.mode });
          if (modeError) { setNotice(`Rule saved Off. ${modeError.message}`); set("mode", "off"); }
        }
        set("key", key);
        setNotice(`Saved ${draft.mode === "off" ? "Off" : `in ${draft.mode} mode`}.`);
        await onSaved(key);
        await loadPreview(key);
      } catch (error) {
        setNotice(error?.message || "Could not save this rule. Please try again.");
      }
    });
  }

  function loadGroupPreview() {
    startTransition(async () => {
      setNotice("");
      const { data, error } = await createClient().rpc("wa_v3_module_preview", { p_group: draft.dedupe_group.trim(), p_limit: 200 });
      if (error) { setNotice(error.message); return; }
      setGroupPreview(data);
    });
  }

  function testSend() {
    if (!draft.key) return;
    startTransition(async () => {
      setNotice("");
      try {
        const { error } = await createClient().rpc("wa_v3_test_send", { p_key: draft.key });
        setNotice(error ? error.message : "Test message queued to the saved test number only.");
      } catch (error) { setNotice(error?.message || "Could not queue the test message."); }
    });
  }

  return <Card title={draft.key ? "Edit WhatsApp rule" : "New WhatsApp rule"} className="border-primary/30">
    <form className="space-y-5" onSubmit={submit}>
      <section className="space-y-3">
        <h3 className="font-semibold">Name</h3>
        <label className="label">Rule name<input autoFocus className="input" required minLength={1} maxLength={80} value={draft.title} onChange={(event) => set("title", event.target.value)} /></label>
        <label className="label">Notes (optional)<textarea className="input min-h-20" maxLength={500} value={draft.description} onChange={(event) => set("description", event.target.value)} /></label>
      </section>

      <section className="space-y-3">
        <h3 className="font-semibold">When should it run?</h3>
        <label className="label">Timing<select className="input" value={timingMode} onChange={(event) => { const mode = event.target.value; setTiming("mode", mode); if (mode === "before" && !BEFORE_KINDS.includes(draft.event_kind)) set("event_kind", catalog.events.find((item) => BEFORE_KINDS.includes(item.kind) && item.available)?.kind || ""); else if (mode === "after" && !draft.event_kind) set("event_kind", catalog.events.find((item) => item.available)?.kind || ""); }}>
          {timingChoices.map((mode) => <option key={mode} value={mode}>{mode === "after" ? "After an event" : mode === "before" ? "Before a scheduled event" : mode === "once" ? "Once, at a date and time" : mode === "inactivity" ? "After no activity" : mode === "check" ? "Check conditions daily" : `${mode[0].toUpperCase()}${mode.slice(1)}`}</option>)}
        </select></label>
        {["after", "before"].includes(timingMode) && <>
          <label className="label">Event<select className="input" required value={draft.event_kind} onChange={(event) => set("event_kind", event.target.value)}>
            <option value="">Choose an event</option>{events.map((item) => <option key={item.kind} value={item.kind} disabled={!item.available}>{item.label}{item.available ? "" : " — coming soon"}</option>)}
          </select></label>
          {selectedEvent?.param && <label className="label">{selectedEvent.param === "pct" ? "Video percentage" : "Value to reach"}
            <input className="input" type="number" min={selectedEvent.param === "pct" ? 10 : 0} max={selectedEvent.param === "pct" ? 100 : 999999} step={selectedEvent.param === "pct" ? 10 : 1}
              value={draft.event_params[selectedEvent.param === "pct" ? "pct" : "value"] || ""} onChange={(event) => setEventParam(selectedEvent.param === "pct" ? "pct" : "value", event.target.value)} required />
          </label>}
          {selectedEvent?.has_module && <label className="label">Module (optional)<select className="input" value={draft.event_params.module || ""} onChange={(event) => setEventParam("module", event.target.value)}><option value="">Any module</option>{(catalog?.modules || []).map((m) => <option key={m.position} value={m.position}>{m.label}: {m.title}</option>)}</select></label>}
          <label className="label">{timingMode === "before" ? "Remind before (minutes)" : "Wait after event (minutes)"}<input className="input" type="number" min="0" max="999999" value={draft.timing.minutes ?? 0} onChange={(event) => setTiming("minutes", Number(event.target.value))} /></label>
        </>}
        {timingMode === "once" && <label className="label">Date and time (India time)<input className="input" required type="datetime-local" value={istToInput(draft.timing.at)} onChange={(event) => setTiming("at", inputToIst(event.target.value))} /></label>}
        {timingMode === "monthly" && <label className="label">Day of month (1–28)<input className="input" type="number" min="1" max="28" value={draft.timing.day ?? 1} onChange={(event) => setTiming("day", Number(event.target.value))} /></label>}
        {timingMode === "inactivity" && <label className="label">No activity in<select className="input" value={draft.timing.what || "learning"} onChange={(event) => setTiming("what", event.target.value)}><option value="login">Login</option><option value="learning">Learning</option><option value="video">Video</option></select></label>}
        {timingMode === "inactivity" && <label className="label">For this many minutes<input className="input" type="number" min="1" max="999999" value={draft.timing.minutes ?? 10080} onChange={(event) => setTiming("minutes", Number(event.target.value))} /></label>}
        {CLOCK_MODES.includes(timingMode) && <label className="label">Run time (India time)<input className="input" type="time" value={draft.at_time} onChange={(event) => set("at_time", event.target.value)} /></label>}
        {timingMode === "weekly" && <fieldset className="space-y-2"><legend className="label">Days</legend><div className="flex flex-wrap gap-2">{WEEKDAYS.map(([day, label]) => <label key={day} className="flex min-h-11 items-center gap-2 rounded-lg border border-border px-3"><input type="checkbox" checked={draft.days.includes(day)} onChange={() => toggleDay(day)} />{label}</label>)}</div></fieldset>}
      </section>

      <section className="space-y-3">
        <h3 className="font-semibold">Who should get it?</h3>
        <label className="label">Saved audience<select className="input" value={draft.segment_id} onChange={(event) => set("segment_id", event.target.value)}><option value="">Everyone who matches</option>{(catalog.segments || []).map((segment) => <option key={segment.id} value={segment.id}>{segment.name}</option>)}</select></label>
        <p className="text-xs text-muted">Need a new audience? Make it in <Link className="underline" href="/admin/automations?tab=audiences">Audiences</Link>; it appears here when you reopen this rule. Saving the rule updates who gets it.</p>
        <V3ConditionBuilder value={draft.cond_tree} onChange={(value) => set("cond_tree", value)} catalog={catalog} title="Conditions" />
        <V3ConditionBuilder value={draft.stop_tree} onChange={(value) => set("stop_tree", value)} catalog={catalog} title="Stop conditions" />
      </section>

      <section className="space-y-3">
        <h3 className="font-semibold">Message</h3>
        <label className="label">Template group<select className="input" required value={draft.template_key} onChange={(event) => set("template_key", event.target.value)}><option value="">Choose a template group</option>{groupedTemplates.map((group) => <option key={group.id} value={group.key}>{group.label}</option>)}</select></label>
        {draft.template_key && <RuleContext rule={draft} catalog={catalog} segments={segments} />}
        {(() => {
          const chosen = groupedTemplates.find((group) => group.key === draft.template_key);
          if (groupedTemplates.length === 0) return <p role="alert" className="text-sm text-amber-700">No templates yet. Open <Link className="underline" href="/admin/automations?tab=templates">Templates</Link> and click <b>Create template</b>.</p>;
          if (chosen && !chosen.ready) return <p role="alert" className="text-sm text-amber-700">This template is <b>not ready</b>: nothing will be sent until you open <Link className="underline" href="/admin/automations?tab=templates">Templates</Link>, click <b>Edit</b> on it, tick <b>Can be sent</b> and save. You can still save this rule now.</p>;
          if (chosen && chosen.items.length === 1 && chosen.items[0].language === "en" && draft.recipient !== "student" && !chosen.items[0].parent_english_ok) return <p className="text-sm text-amber-700">No Kannada version: parents will be skipped. Pair a Kannada template in Templates, or tick <b>parent English OK</b>.</p>;
          return null;
        })()}
        <p className="text-xs text-muted">Parents get Kannada and students’ own numbers get English. Pair both languages under Templates or some messages may be skipped.</p>
        <label className="label">Send to<select className="input" value={draft.recipient} onChange={(event) => set("recipient", event.target.value)}><option value="student">Student (own number, if available)</option><option value="parent">Parent</option><option value="both">Student and parent</option></select></label>
        <label className="label">Purpose<select className="input" value={draft.purpose} onChange={(event) => set("purpose", event.target.value)}>{(catalog.purposes || ["conversion", "learning", "service"]).map((purpose) => <option key={purpose} value={purpose}>{purpose[0].toUpperCase() + purpose.slice(1)}</option>)}</select></label>
      </section>

      <section className="space-y-3">
        <h3 className="font-semibold">Limits and mode</h3>
        <label className="label">Frequency<select className="input" value={draft.frequency} onChange={(event) => { const v = event.target.value; set("frequency", v); if (v === "once_per_module" && !draft.module_source) set("module_source", CLOCK_MODES.includes(timingMode) ? "current" : "event"); }}>{(catalog.frequencies || []).map((frequency) => <option key={frequency} value={frequency}>{frequency.replaceAll("_", " ")}</option>)}</select></label>
        <div className="grid gap-3 sm:grid-cols-2">
          <label className="label">Max sends per person (optional)<input className="input" type="number" min="1" max="32767" value={draft.max_sends} onChange={(event) => set("max_sends", event.target.value)} /></label>
          <label className="label">Minimum gap (minutes)<input className="input" type="number" min="0" max="999999" value={draft.min_gap_minutes} onChange={(event) => set("min_gap_minutes", event.target.value)} /></label>
          <label className="label">Message expiry (hours)<input className="input" type="number" min="1" max="720" value={draft.expiry_hours} onChange={(event) => set("expiry_hours", event.target.value)} /></label>
          <label className="label">Priority<input className="input" type="number" min="-32768" max="32767" value={draft.priority} onChange={(event) => set("priority", event.target.value)} /></label>
        </div>
        <label className="label">Module the message is about<select className="input" value={draft.module_source} onChange={(event) => { const v = event.target.value; set("module_source", v); if (v === "current") set("frequency", "once_per_module"); }}>
          <option value="">None / fixed module in the conditions</option><option value="event">The event&apos;s module</option><option value="current">Each student&apos;s current module (batch schedule)</option>
        </select></label>
        {draft.module_source === "current" && <p className="text-xs text-muted">Every filler and every “Current module” condition uses the module unlocked for that student&apos;s batch. Sent once per student per module; schedule rules only (weekly, daily, monthly).</p>}
        <label className="flex min-h-11 items-center gap-2 text-sm"><input type="checkbox" checked={draft.media_url === "module:thumbnail"} onChange={(event) => set("media_url", event.target.checked ? "module:thumbnail" : "")} />Use the module&apos;s picture as the header image</label>
        <label className="label">No-repeat group (optional)<input className="input" list="dedupe-groups" maxLength={40} pattern="[a-z0-9_]*" placeholder="e.g. parent_progress" value={draft.dedupe_group} onChange={(event) => set("dedupe_group", event.target.value.toLowerCase())} /></label>
        <datalist id="dedupe-groups">{(catalog.dedupe_groups || []).map((group) => <option key={group} value={group} />)}</datalist>
        <p className="text-xs text-muted">Rules in the same group send at most one message per person (per module when the rule follows a module). A higher priority rule replaces a waiting lower one; once one is sent, the others are skipped. Failed or cancelled messages don&apos;t count.</p>
        <label className="label">Mode<select className="input" value={draft.mode} onChange={(event) => set("mode", event.target.value)}><option value="off">Off</option><option value="test">Test (saved test number only)</option><option value="on">On</option></select></label>
        <p className="text-sm text-muted">Every send is checked again. Each number can get up to 1 marketing and 2 utility messages per day. More wait until the next day; student numbers wait until school is over.</p>
      </section>

      <p role="status" className="text-sm">{notice}</p>
      <div className="flex flex-wrap gap-2"><button className="btn-primary min-h-11" disabled={pending}>{pending ? "Saving…" : "Save rule"}</button><button type="button" className="btn-secondary min-h-11" disabled={pending} onClick={onClose}>Close</button></div>
    </form>

    {draft.key && <section className="mt-6 space-y-3 border-t border-border pt-5">
      <div className="flex flex-wrap items-center justify-between gap-2"><h3 className="font-semibold">Preview</h3><button className="btn-secondary min-h-11" disabled={pending} onClick={() => startTransition(async () => { try { await loadPreview(draft.key); setNotice(""); } catch (error) { setNotice(error.message); } })}>Refresh preview</button></div>
      {stale && <p role="status" className="rounded-lg bg-surface-2 p-2 text-sm">You changed the rule. Save it to update this preview.</p>}
      {preview && <>
        <p className="text-sm">{preview.count} recipient numbers ({preview.people} people) match{Object.entries(preview.by_role || {}).map(([role, count]) => ` · ${count} ${role}`).join("")}</p>
        {preview.sample?.length > 0 && <p className="text-sm text-muted">Example names: {preview.sample.join(", ")}</p>}
        {preview.excluded?.length > 0 && <div className="space-y-1 text-sm"><p className="font-medium">Not included</p>{preview.excluded.map((item) => <p key={item.reason} className="text-muted">{item.reason}: {item.count}</p>)}</div>}
        {preview.message && <div className="space-y-2 rounded-xl border border-border p-3 text-sm">
          <p className="font-medium">Example message for {preview.message.name}</p>
          <p className="whitespace-pre-wrap break-words">{preview.message.text}</p>
          {!preview.message.ready && <p role="alert" className="text-amber-700">Some message values are missing. Check the template and saved fields before sending.</p>}
        </div>}
        {samples.length > 0 && <div className="space-y-2"><p className="text-sm font-medium">Sample recipient (number is masked)</p>{samples.slice(0, 3).map((sample, index) => <div key={`${sample.student_id || sample.lead_id}-${index}`} className="rounded-lg bg-surface-2 p-3 text-sm"><span className="font-medium">{sample.name}</span> · <span className="capitalize">{sample.role}</span> · {sample.lang === "kn" ? "Kannada" : "English"}<br /><span className="text-muted">{sample.phone} · {catalog.templates?.find((template) => template.key === sample.template_key)?.title?.trim() || "Template unavailable"}</span></div>)}</div>}
        <button type="button" className="btn-secondary min-h-11" disabled={pending || !preview.count} onClick={testSend}>Send test to saved test number</button>
      </>}
      {draft.dedupe_group && <div className="space-y-2">
        <button type="button" className="btn-secondary min-h-11" disabled={pending} onClick={loadGroupPreview}>Preview the whole group by student</button>
        <p className="text-xs text-muted">Read-only: shows what each student would get on the next run. Nothing is sent or saved.</p>
        {groupPreview && <>
          <p className="text-sm">{groupPreview.total} students · {Object.entries(groupPreview.by_outcome || {}).map(([k, v]) => `${k}: ${v}`).join(" · ")}</p>
          <div className="space-y-2">{(groupPreview.rows || []).map((row, index) => <div key={index} className={`rounded-lg p-3 text-sm ${row.eligible ? "bg-success-soft" : "bg-surface-2"}`}>
            <p className="font-medium">{row.student} · {row.school || "No school"}{row.batch ? ` (batch from ${row.batch})` : ""}</p>
            <p>Module {row.module ?? "—"}{row.module_title ? `: ${row.module_title}` : ""} · video {row.video_pct ?? "no video"}{row.video_pct != null ? "%" : ""}</p>
            {row.category && <p>Report: <b>{row.category}</b> · {row.template} ({row.campaign})</p>}
            {row.values && <p className="break-words text-muted">Values: {row.values.join(" | ")}</p>}
            {row.send_at && <p className="text-muted">Next run: {new Date(row.send_at).toLocaleString("en-IN", { timeZone: "Asia/Kolkata", weekday: "short", day: "2-digit", month: "short", hour: "2-digit", minute: "2-digit" })} IST</p>}
            {!row.eligible && <p className="text-amber-700">Skipped: {row.reason}</p>}
          </div>)}</div>
        </>}
      </div>}
    </section>}
    <div className="mt-5 flex flex-wrap gap-2 text-xs text-muted"><Badge tone="neutral">New rules are saved Off</Badge><span>Test mode sends only to the saved test number.</span></div>
  </Card>;
}

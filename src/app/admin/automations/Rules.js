"use client";

import { useState, useTransition } from "react";
import { useRouter } from "next/navigation";
import { Card, Badge, StatCard } from "@/components/ui";
import { createClient } from "@/lib/supabase/client";
import { saveCustomRule, saveAutomation, deleteCustomRule } from "./actions";
import { isoToIst, istToIso, splitDelay, joinDelay, WEEKDAYS } from "@/lib/custom-rules";
import { DeliveryOptions } from "./Outreach";

// Studio → WhatsApp → Rules. The owner builds every rule: when, who (a saved audience), which template, limits.
const TRIGGERS = [
  ["signup", "On login (first sign-in)", "delay"],
  ["access", "On enrolment", "delay"],
  ["module_open", "When a module unlocks for their batch", "module"],
  ["module_done", "When they finish a module (video, quiz and assignment)", "module"],
  ["m0_done", "When they finish Module 0", "delay"],
  ["quiz_passed", "When they pass a quiz", "delay"],
  ["course_done", "When they get their certificate", "delay"],
  ["weekly", "Weekly on chosen days", "weekly"],
  ["date", "Once, at a date and time", "date"],
  ["streak", "Learning streak: active this many weeks in a row", "milestone"],
  ["top_school", "In the top 3 of their school (checked daily)", "milestone"],
];
const STOPS = [["enrolled", "They enrol"], ["module_done", "They finish the module"], ["quiz_passed", "They pass the module's quiz"]];
const kindOf = (trigger) => TRIGGERS.find(([t]) => t === trigger)?.[2];
const labelOf = (trigger) => TRIGGERS.find(([t]) => t === trigger)?.[1] ?? trigger;
const when = (iso) => (iso ? new Date(iso).toLocaleString("en-IN", { timeZone: "Asia/Kolkata", day: "numeric", month: "short", hour: "numeric", minute: "2-digit" }) : "Not yet");

export default function Rules({ rules, templates, audiences, modules }) {
  const [editing, setEditing] = useState(null);
  const [revision, setRevision] = useState(0);
  const [notice, setNotice] = useState("");
  const [pending, start] = useTransition();
  const router = useRouter();
  const edit = (rule) => { setEditing(rule); setRevision((r) => r + 1); };
  const run = (operation) => start(async () => {
    try { const result = await operation(); setNotice(result?.error?.message || result?.error || "Saved"); router.refresh(); }
    catch { setNotice("Could not save. Please try again."); }
  });
  const custom = rules.filter((r) => r.custom);
  return <div className="space-y-4">
    <Card title="Your rules" action={<button className="btn-primary" onClick={() => edit({})}>Create rule</button>}>
      <p className="text-sm text-muted">Pick when to send, who gets it (a saved audience) and which template. New rules start off.
        Nobody gets more than the weekly limit (Broadcast → Sending settings), and a rule pauses itself if too many people opt out.</p>
      {!custom.length && <p className="mt-3 text-sm">No rules yet. Create your first rule to get started.</p>}
    </Card>
    <p role="status" className="text-sm">{notice}</p>
    {editing && <RuleEditor key={revision} rule={editing} templates={templates} audiences={audiences} modules={modules} close={() => setEditing(null)} />}
    {rules.map((rule) => {
      const audience = audiences.find((a) => a.id === rule.segment_id);
      return <Card key={rule.key} title={rule.title} action={<Badge tone={rule.enabled ? "success" : "neutral"}>{rule.enabled ? "On" : "Off"}</Badge>}>
        {rule.paused_reason && <p role="alert" className="mb-2 rounded-xl bg-warning/10 p-3 text-sm"><b>Paused:</b> {rule.paused_reason} Check the template and audience, then turn it on again.</p>}
        {rule.custom && <p className="text-sm">{labelOf(rule.trigger)}{rule.repeat_days ? ` · repeats every ${rule.repeat_days} days` : ""}{rule.max_sends ? ` · max ${rule.max_sends}` : ""}{rule.stop_when?.length ? ` · stops when ${rule.stop_when.map((s) => STOPS.find(([k]) => k === s)?.[1].toLowerCase()).join(" or ")}` : ""}{rule.skip_cap ? " · important" : ""}</p>}
        <p className="text-sm text-muted">Template: {templates.find((t) => t.key === rule.template_key)?.title || "Choose a template"} · Audience: {audience ? `${audience.name}${audience.recipient === "both" ? " (parent + student)" : ` (${audience.recipient})`}` : "Everyone"}</p>
        <div className="mt-3 flex flex-wrap gap-2">
          <button className={rule.enabled ? "btn-primary" : "btn-secondary"} aria-pressed={rule.enabled} disabled={pending || !rule.template_key} onClick={() => run(() => saveAutomation(rule.key, rule.campaign, !rule.enabled, rule.template_key))}>{rule.enabled ? "Turn off" : "Turn on"}</button>
          {rule.custom && <>
            <button className="btn-secondary" onClick={() => edit(rule)}>Edit</button>
            <button className="btn-secondary" disabled={pending} onClick={() => run(() => createClient().rpc("admin_wa_duplicate", { p_key: rule.key }))}>Duplicate</button>
            <button className="btn-secondary" disabled={pending} onClick={() => { if (window.confirm(`Delete “${rule.title}”? Its send history goes too.`)) run(() => deleteCustomRule(rule.key)); }}>Delete</button>
          </>}
          {!rule.custom && <p className="text-sm text-muted">Older built-in rule. Turn it off here; create a new rule to replace it.</p>}
        </div>
        {rule.custom && <DeliveryOptions rule={rule} />}
        <RuleAnalytics ruleKey={rule.key} />
        <RuleTest rule={rule} template={templates.find((t) => t.key === rule.template_key)} />
      </Card>;
    })}
  </div>;
}

function RuleEditor({ rule, templates, audiences, modules, close }) {
  const delay = splitDelay(rule.delay_minutes || 0);
  const [draft, setDraft] = useState({
    title: "", template_key: "", segment_id: "", trigger: "signup", aud_module: "", max_sends: "", repeat_days: "", streak_weeks: 3,
    test_only: false, skip_cap: false, send_values: {}, stop_when: [], days: [], at_time: "",
    ...rule,
    trigger: rule.trigger || "signup",
    aud_module: rule.aud_module ?? "", max_sends: rule.max_sends ?? "", repeat_days: rule.repeat_days ?? "",
    streak_weeks: rule.streak_weeks ?? 3, at_time: rule.at_time ? String(rule.at_time).slice(0, 5) : "",
    stop_when: rule.stop_when ?? [], days: (rule.days ?? []).map(Number),
    amount: delay.amount, unit: delay.unit, runAt: isoToIst(rule.run_at),
  });
  const [notice, setNotice] = useState("");
  const [pending, start] = useTransition();
  const router = useRouter();
  const set = (key, value) => setDraft((d) => ({ ...d, [key]: value }));
  const toggle = (key, value) => setDraft((d) => ({ ...d, [key]: d[key].includes(value) ? d[key].filter((v) => v !== value) : [...d[key], value] }));
  const kind = kindOf(draft.trigger);
  const template = templates.find((t) => t.key === draft.template_key);
  return <Card title={rule.key ? "Edit rule" : "Create rule"}><form className="space-y-4" onSubmit={(e) => {
    e.preventDefault();
    if (!kind) return setNotice("This older trigger can't be edited here. Create a new rule instead.");
    if (kind === "weekly" && !draft.days.length) return setNotice("Pick at least one day of the week.");
    const audience = audiences.find((a) => a.id === draft.segment_id);
    start(async () => {
      try {
        const result = await saveCustomRule({
          ...rule, key: rule.key || null, title: draft.title, template_key: draft.template_key, send_values: draft.send_values,
          segment_id: draft.segment_id || null, trigger: draft.trigger,
          aud_module: kind === "module" && draft.aud_module !== "" ? Number(draft.aud_module) : null,
          delay_minutes: ["delay", "module"].includes(kind) ? joinDelay(draft.amount, draft.unit) : 0,
          run_at: ["date", "weekly"].includes(kind) ? istToIso(draft.runAt) : null,
          at_time: draft.at_time || null,
          days: kind === "weekly" ? draft.days : null,
          repeat_days: kind === "date" || draft.repeat_days === "" ? null : Number(draft.repeat_days),
          streak_weeks: draft.trigger === "streak" ? Number(draft.streak_weeks) : null,
          stop_when: draft.stop_when, skip_cap: draft.skip_cap,
          recipient: audience?.recipient || "parent", aud_stage: audience?.stage || "any", aud_school: audience?.school || null,
          aud_grade: audience?.grade || null, aud_m0: audience?.m0 || null,
          max_sends: draft.max_sends === "" ? null : Number(draft.max_sends),
          per_event: rule.per_event ?? true, from_hour: rule.from_hour ?? 9, to_hour: rule.to_hour ?? 21,
        });
        if (!result.ok) return setNotice(result.error);
        const options = await createClient().rpc("admin_wa_rule_options", { p_key: result.key || rule.key, p_test: draft.test_only, p_priority: rule.priority || 0, p_expiry: rule.expiry_hours || 24, p_media: rule.media_url || null });
        if (options.error) { router.refresh(); return setNotice("Rule saved, but test mode could not be saved. Reopen the rule and check test mode before switching it on."); }
        router.refresh(); close();
      } catch { setNotice("Could not save. Please try again."); }
    });
  }}>
    <fieldset disabled={pending} className="space-y-4">
      <label className="label">Rule name<input className="input" required maxLength={80} value={draft.title} onChange={(e) => set("title", e.target.value)} /></label>
      <label className="label">Template<select className="input" required value={draft.template_key} onChange={(e) => set("template_key", e.target.value)}><option value="">Choose a template</option>{templates.map((t) => <option key={t.key} value={t.key}>{t.title}</option>)}</select></label>
      {(template?.params || []).filter((p) => p.startsWith("input:")).map((p) => <label key={p} className="label">{p.slice(6)}<input className="input" required maxLength={60} value={draft.send_values?.[p.slice(6)] || ""} onChange={(e) => set("send_values", { ...draft.send_values, [p.slice(6)]: e.target.value })} /></label>)}
      <label className="label">Audience<select className="input" value={draft.segment_id || ""} onChange={(e) => set("segment_id", e.target.value)}><option value="">Everyone (parents)</option>{audiences.map((a) => <option key={a.id} value={a.id}>{a.name}{a.recipient === "both" ? " · parent + student" : ` · ${a.recipient}`}</option>)}</select></label>

      <label className="label">When<select className="input" value={draft.trigger} onChange={(e) => set("trigger", e.target.value)}>
        {TRIGGERS.map(([value, label]) => <option key={value} value={value}>{label}</option>)}
        {!kind && <option disabled value={draft.trigger}>Older trigger: {draft.trigger}</option>}
      </select></label>
      {kind === "module" && <label className="label">Module<select className="input" required={draft.trigger === "module_open"} value={draft.aud_module} onChange={(e) => set("aud_module", e.target.value)}>{draft.trigger === "module_done" && <option value="">Any module</option>}{draft.trigger === "module_open" && <option value="">Choose a module</option>}{modules.map((m) => <option key={m.id} value={m.position}>{m.label ?? `Module ${m.position}`}: {m.title}</option>)}</select></label>}
      {["delay", "module"].includes(kind) && <div className="grid grid-cols-2 gap-3"><label className="label">Wait before sending<input className="input" type="number" min="0" max="365" required value={draft.amount} onChange={(e) => set("amount", e.target.value)} /></label><label className="label">Unit<select className="input" value={draft.unit} onChange={(e) => set("unit", e.target.value)}><option value="minutes">Minutes</option><option value="hours">Hours</option><option value="days">Days</option></select></label></div>}
      {kind === "weekly" && <fieldset className="space-y-2"><legend className="label">Days</legend><div className="flex flex-wrap gap-2">{WEEKDAYS.map(([n, d]) => <label key={n} className="flex min-h-11 items-center gap-1 text-sm"><input type="checkbox" checked={draft.days.includes(n)} onChange={() => toggle("days", n)} />{d}</label>)}</div></fieldset>}
      {["date", "weekly"].includes(kind) && <label className="label">{kind === "weekly" ? "Starting from (India time; the time is the send time)" : "Date and time (India time)"}<input className="input" type="datetime-local" required value={draft.runAt} onChange={(e) => set("runAt", e.target.value)} /></label>}
      {draft.trigger === "streak" && <label className="label">Weeks in a row<input className="input" type="number" min="2" max="12" required value={draft.streak_weeks} onChange={(e) => set("streak_weeks", e.target.value)} /></label>}
      {["delay", "module", "milestone"].includes(kind) && <label className="label">Send at (India time, optional{kind === "milestone" ? "; default 6pm" : ""})<input className="input" type="time" value={draft.at_time} onChange={(e) => set("at_time", e.target.value)} /></label>}

      {kind !== "date" && <label className="label">Repeat every (days, optional)<input className="input" type="number" min="1" max="60" placeholder="Send once" value={draft.repeat_days} onChange={(e) => set("repeat_days", e.target.value)} /></label>}
      <label className="label">Max sends per person (optional)<input className="input" type="number" min="1" max="50" value={draft.max_sends} onChange={(e) => set("max_sends", e.target.value)} /></label>
      <fieldset className="space-y-1"><legend className="label">Stop sending when (optional)</legend>{STOPS.map(([value, label]) => <label key={value} className="flex min-h-11 items-center gap-2 text-sm"><input type="checkbox" checked={draft.stop_when.includes(value)} onChange={() => toggle("stop_when", value)} />{label}</label>)}</fieldset>
      <label className="flex min-h-11 items-center gap-2 text-sm"><input type="checkbox" checked={draft.skip_cap} onChange={(e) => set("skip_cap", e.target.checked)} />Important: always send, even past the weekly limit (use for confirmations only)</label>
      <label className="flex min-h-11 items-center gap-2 text-sm"><input type="checkbox" checked={draft.test_only} onChange={(e) => set("test_only", e.target.checked)} />Test mode: send only to my saved test number</label>
      <p className="text-sm text-muted">Messages go out between 9am and 9pm India time. Preview and test a saved rule before switching it on.</p>
    </fieldset>
    <p role="status" className="text-sm">{notice}</p>
    <div className="flex flex-wrap gap-2"><button className="btn-primary" disabled={pending || !kind}>Save rule</button><button type="button" className="btn-secondary" disabled={pending} onClick={close}>Cancel</button></div>
  </form></Card>;
}

function RuleAnalytics({ ruleKey }) {
  const [stats, setStats] = useState(null);
  const [notice, setNotice] = useState("");
  const [pending, start] = useTransition();
  const cards = [["sent", "Sent"], ["failed", "Failed"], ["skipped", "Not sent"], ["opted_out", "Opted out"], ["converted", "Came back to learn (7 days)"], ["enrolled", "Enrolled (7 days)"], ["revenue", "Revenue ₹ (7 days)"], ["waiting", "Waiting"]];
  return <details className="mt-3"><summary className="cursor-pointer py-3 font-semibold">Results</summary>
    <button className="btn-secondary" disabled={pending} onClick={() => start(async () => {
      try { const { data, error } = await createClient().rpc("wa_rule_stats", { p_rule: ruleKey }); setStats(error ? null : data); setNotice(error ? "Could not load results. Please try again." : ""); }
      catch { setNotice("Could not load results. Please try again."); }
    })}>Load results</button>
    <p role="status" className="my-3 text-sm">{notice}</p>
    {stats && <>
      <p className="mb-3 text-sm text-muted">Last sent: {when(stats.last_sent_at)} · {stats.students_reached} students reached. Test sends are left out. Delivered and read are in AiSensy.</p>
      <div className="grid grid-cols-2 gap-3">{cards.map(([key, label]) => <StatCard key={key} label={label} value={stats[key] ?? "—"} />)}</div>
      {Object.keys(stats.skip_reasons || {}).length > 0 && <p className="mt-3 text-sm text-muted">Not sent because: {Object.entries(stats.skip_reasons).map(([why, n]) => `${why} (${n})`).join(" · ")}</p>}
    </>}
  </details>;
}

function RuleTest({ rule, template }) {
  const [preview, setPreview] = useState(null);
  const [notice, setNotice] = useState("");
  const [pending, start] = useTransition();
  return <div className="mt-3 space-y-3">
    <button className="btn-secondary" disabled={pending || !rule.segment_id || !template} onClick={() => start(async () => {
      setPreview(null);
      try { const { data, error } = await createClient().rpc("wa_preview", { p_segment: rule.segment_id, p_template: rule.template_key, p_values: rule.send_values || {} }); setPreview(error ? null : data); setNotice(error ? "Could not preview. Please try again." : data?.error || ""); }
      catch { setNotice("Could not preview. Please try again."); }
    })}>Preview with a real student</button>
    <p className="text-xs text-muted">Fills the template for one person in the saved audience. It doesn&apos;t check the rule&apos;s timing.</p>
    {preview?.params && <div className="rounded-xl bg-surface-2 p-3"><p className="font-semibold">{preview.name || "Audience preview"}</p><p className="whitespace-pre-wrap break-words">{template?.body?.replace(/\{\{(\d+)\}\}/g, (_, n) => preview.params[Number(n) - 1] || "[Missing value]")}</p></div>}
    <button className="btn-secondary" disabled={pending || !preview?.ready} onClick={() => start(async () => {
      try { const { error } = await createClient().rpc("wa_queue_test", { p_template: rule.template_key, p_params: preview.params, p_media: rule.media_url || null }); setNotice(error ? "Could not queue the test. Check your test number and template." : "Test queued for your saved test number."); }
      catch { setNotice("Could not queue the test. Please try again."); }
    })}>Send test</button>
    <p role="status" className="text-sm">{notice}</p>
  </div>;
}

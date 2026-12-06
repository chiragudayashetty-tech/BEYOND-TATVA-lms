"use client";

import { useState, useTransition } from "react";
import { useRouter } from "next/navigation";
import Link from "next/link";
import { Badge, Card, Empty } from "@/components/ui";
import { createClient } from "@/lib/supabase/client";
import { RuleContext, SendingLimits, WaitingTime } from "./RuleContext";
import { trigger } from "./ruleTiming";
import V3DecisionLog from "./V3DecisionLog";
import V3RuleEditor from "./V3RuleEditor";

const MODES = { off: ["neutral", "Off"], test: ["warning", "Test"], on: ["success", "On"] };

export default function V3Rules({ rules, catalog, archived, segments, settings, selectedKey }) {
  const [notice, setNotice] = useState("");
  const [editing, setEditing] = useState(null);
  const [pending, startTransition] = useTransition();
  const router = useRouter();

  function run(rpc, args, success) {
    startTransition(async () => {
      setNotice("");
      try {
        const { error } = await createClient().rpc(rpc, args);
        if (error) { setNotice(error.message); return; }
        setNotice(success);
        router.refresh();
      } catch (error) {
        setNotice(error?.message || "Could not update this rule. Please try again.");
      }
    });
  }

  const rule = rules.find(r => r.key === selectedKey);
  const base = "/admin/automations?tab=auto" + (archived ? "&archived=1" : "");
  const templates = catalog.templates || [];
  const templateFor = r => templates.find(t => t.key === r.template_key);
  const marketingService = rules.some(r => {
    const t = templateFor(r);
    return r.purpose === "service" && (t?.category === "marketing" || (t?.group_key && templates.some(v => v.group_key === t.group_key && v.category === "marketing")));
  });
  if (editing) return <V3RuleEditor key={editing.key || "new"} rule={editing.key ? editing : null} catalog={catalog} segments={segments} onClose={() => setEditing(null)} onSaved={() => router.refresh()} />;
  if (!rule) return <div className="space-y-4">
    {marketingService && <p className="rounded-xl border border-border bg-surface-2 px-4 py-3 text-sm">Some service rules use marketing templates. They share the daily marketing allowance and WhatsApp may decline them (131049).</p>}
    <Card title="Automation rules" action={!archived && <button className="btn-primary" onClick={() => setEditing({})}>New rule</button>}>
      <nav className="mb-4 flex gap-2"><Link className={archived ? "btn-secondary" : "btn-primary"} href="?tab=auto">Current</Link><Link className={archived ? "btn-primary" : "btn-secondary"} href="?tab=auto&archived=1">Archived</Link></nav>
      {rules.length ? <ul className="divide-y divide-border">{rules.map(r => {
        const t = templateFor(r);
        const [tone,label] = MODES[r.mode] || MODES.off;
        return <li key={r.key}><Link href={base + "&detail=" + encodeURIComponent(r.key)} className="grid items-center gap-2 rounded-lg py-4 hover:bg-surface-2 sm:grid-cols-[1.4fr_1fr_auto]">
          <div><div className="flex flex-wrap items-center gap-2"><b>{r.title.trim()}</b><Badge tone={tone}>{label}</Badge></div><p className="mt-1 text-sm capitalize text-muted">{trigger(r,catalog)}</p></div>
          <div className="text-sm">{t?.title?.trim() || "Template unavailable"}<p className="flex items-center gap-1.5 text-xs capitalize text-muted"><i className={`size-2 rounded-full ${t?.category === "marketing" ? "bg-amber-500" : "bg-primary"}`}/>{t?.category || "Category unavailable"}</p></div>
          <div className="text-sm tabular-nums">{r.sent_7d || 0} sent this week · {r.queued || 0} waiting <span aria-hidden>›</span></div>
        </Link></li>;
      })}</ul> : <Empty title={archived ? "No archived rules" : "No current rules"} body="New rules start Off so you can preview them before sending." />}
    </Card></div>;
  return <div className="space-y-4">
    <Link href={base} className="btn-secondary">← Rules</Link>
    <Card title={rule.title} action={<Badge tone={MODES[rule.mode]?.[0]}>{MODES[rule.mode]?.[1]}</Badge>}>
      <p className="mb-4 text-sm text-muted">{trigger(rule,catalog)}{["after","before"].includes(rule.timing?.mode) && (rule.timing.minutes ? ` · ${rule.timing.minutes} minutes ${rule.timing.mode} the event` : " · Right away")}</p>
              {rule.waitingMessage && <WaitingTime message={rule.waitingMessage} />}
              <RuleContext rule={rule} catalog={catalog} segments={segments} />
      <dl className="mt-5 grid grid-cols-2 gap-3 border-t border-border pt-4 sm:grid-cols-4">
        {[["Sent this week",rule.sent_7d],["Sent today",rule.sent_today],["Skipped today",rule.skipped_today],["Waiting",rule.queued]].map(([name,value]) =>
          <div key={name}><dt className="text-xs text-muted">{name}</dt><dd className="text-lg font-semibold">{value ?? 0}</dd></div>)}
      </dl>
      <Link className="inline-flex min-h-11 items-center text-sm text-primary underline" href={`?tab=messages&status=waiting&rule=${encodeURIComponent(rule.key)}`}>See waiting times and reasons</Link>
      <p className="text-xs text-muted">Last sent · {rule.last_sent ? new Date(rule.last_sent).toLocaleString("en-IN", {timeZone:"Asia/Kolkata",dateStyle:"medium",timeStyle:"short"}) : "Never"}</p>
      {(rule.test_queued > 0 || rule.test_sent_7d > 0) && <p className="mt-2 text-xs text-muted">Test messages · {rule.test_queued ?? 0} waiting · {rule.test_sent_7d ?? 0} sent this week</p>}
    </Card>
    <SendingLimits settings={settings}/>
    <Card title="Activity"><V3DecisionLog rule={rule.key} /></Card>
    <Card title="Rule settings"><div className="flex flex-wrap gap-2">

                {!archived && <label className="sr-only" htmlFor={`mode-${rule.key}`}>Mode for {rule.title}</label>}
                {!archived && <button type="button" className="btn-secondary min-h-11" onClick={() => setEditing(rule)}>Edit</button>}
                {!archived && <select id={`mode-${rule.key}`} className="input min-h-11 w-auto" value={rule.mode || "off"} disabled={pending} onChange={(e) => { const mode = e.target.value; if (mode === "on" && !window.confirm(`Switch "${rule.title}" On? It will message real students and parents.`)) return; run("admin_wa_v3_set_mode", { p_key: rule.key, p_mode: mode }, "Rule mode updated."); }}>
                  <option value="off">Off</option><option value="test">Test</option><option value="on">On</option>
                </select>}
                <button type="button" className="btn-secondary min-h-11" disabled={pending} onClick={() => run("admin_wa_v3_duplicate", { p_key: rule.key }, "Rule duplicated. The copy is Off.")}>Duplicate</button>
                <button type="button" className="btn-secondary min-h-11" disabled={pending} onClick={() => run("admin_wa_v3_archive", { p_key: rule.key, p_archive: !archived }, archived ? "Rule restored. It is Off." : "Rule archived; queued messages are cancelled.")}>{archived ? "Restore" : "Archive"}</button>
              </div>
      <p role="status" className="mt-2 text-sm">{notice}</p>
    </Card>
  </div>;
}

"use client";

import { useState, useTransition } from "react";
import { useRouter } from "next/navigation";
import Link from "next/link";
import { Badge, Card, Empty } from "@/components/ui";
import { createClient } from "@/lib/supabase/client";
import { RuleContext, SendingLimits, WaitingTime } from "./RuleContext";
import V3DecisionLog from "./V3DecisionLog";
import V3RuleEditor from "./V3RuleEditor";

const MODES = { off: ["neutral", "Off"], test: ["warning", "Test"], on: ["success", "On"] };

function eventName(rule, events) {
  if (!rule.event_kind) return rule.timing?.mode || "Scheduled";
  return events.find((event) => event.kind === rule.event_kind)?.label || rule.event_kind.replaceAll("_", " ");
}

export default function V3Rules({ rules, catalog, archived, segments, settings }) {
  const [notice, setNotice] = useState("");
  const [editing, setEditing] = useState(null);
  const [pending, startTransition] = useTransition();
  const events = catalog?.events || [];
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

  return <div className="space-y-4">
    <SendingLimits settings={settings} />
    <Card title="Automation rules" action={!archived && <button type="button" className="btn-primary min-h-11" onClick={() => setEditing({})}>New rule</button>}>
      <p className="mb-4 text-sm text-muted">Save a new rule while it is Off. Check Preview for matching people and exclusions, then send a test to your saved number. Test mode sends only to the saved test number. Each message is checked again before sending; daily limits and school hours can delay it.</p>
      <div className="mb-4 flex flex-wrap gap-2" aria-label="Rule list filter">
        <Link className={`${!archived ? "btn-primary" : "btn-secondary"} min-h-11`} href="/admin/automations?tab=auto">Active rules</Link>
        <Link className={`${archived ? "btn-primary" : "btn-secondary"} min-h-11`} href="/admin/automations?tab=auto&archived=1">Archived</Link>
      </div>
      {rules.length === 0 ? <Empty title={archived ? "No archived rules" : "No v3 rules yet"} body={archived ? "Archived rules will appear here." : "Create a rule to choose when a WhatsApp message should be sent."} /> :
        <ul className="divide-y divide-border">
          {rules.map((rule) => {
            const [tone, label] = MODES[rule.mode] || MODES.off;
            return <li key={rule.key} className="flex flex-col gap-3 py-4 first:pt-0 last:pb-0">
              <div className="flex flex-wrap items-center gap-2">
                <span className="font-semibold">{rule.title}</span><Badge tone={tone}>{label}</Badge>
                <span className="text-sm text-muted">{eventName(rule, events)}</span>
              </div>
              {rule.waitingMessage && <WaitingTime message={rule.waitingMessage} />}
              <RuleContext rule={rule} catalog={catalog} segments={segments} />
              <div className="flex flex-wrap gap-x-4 gap-y-1 text-sm text-muted">
                <span>{rule.sent_7d ?? 0} sent · last 7 days</span>
                <span>{rule.sent_today ?? 0} sent today</span>
                <span>{rule.skipped_today ?? 0} skipped today</span>
                <Link className="inline-flex min-h-11 items-center text-primary underline" href={`/admin/automations?tab=messages&status=waiting&rule=${encodeURIComponent(rule.key)}`}>{rule.queued ?? 0} waiting · See times and reasons</Link>
                {(rule.test_queued > 0 || rule.test_sent_7d > 0) && <span className="text-warning">Test: {rule.test_queued ?? 0} waiting · {rule.test_sent_7d ?? 0} sent (7 days)</span>}
                <span>Last sent: {rule.last_sent ? new Date(rule.last_sent).toLocaleString("en-IN", { timeZone: "Asia/Kolkata", dateStyle: "medium", timeStyle: "short" }) : "Never"}</span>
              </div>
              <div className="flex flex-wrap gap-2">
                {!archived && <label className="sr-only" htmlFor={`mode-${rule.key}`}>Mode for {rule.title}</label>}
                {!archived && <button type="button" className="btn-secondary min-h-11" onClick={() => setEditing(rule)}>Edit</button>}
                {!archived && <select id={`mode-${rule.key}`} className="input min-h-11 w-auto" value={rule.mode || "off"} disabled={pending} onChange={(e) => { const mode = e.target.value; if (mode === "on" && !window.confirm(`Switch "${rule.title}" On? It will message real students and parents.`)) return; run("admin_wa_v3_set_mode", { p_key: rule.key, p_mode: mode }, "Rule mode updated."); }}>
                  <option value="off">Off</option><option value="test">Test</option><option value="on">On</option>
                </select>}
                <button type="button" className="btn-secondary min-h-11" disabled={pending} onClick={() => run("admin_wa_v3_duplicate", { p_key: rule.key }, "Rule duplicated. The copy is Off.")}>Duplicate</button>
                <button type="button" className="btn-secondary min-h-11" disabled={pending} onClick={() => run("admin_wa_v3_archive", { p_key: rule.key, p_archive: !archived }, archived ? "Rule restored. It is Off." : "Rule archived; queued messages are cancelled.")}>{archived ? "Restore" : "Archive"}</button>
              </div>
              <V3DecisionLog rule={rule.key} />
            </li>;
          })}
        </ul>}
      <p role="status" className="mt-3 text-sm">{notice}</p>
    </Card>
    {editing && <V3RuleEditor key={editing.key || "new-rule"} rule={editing.key ? editing : null} catalog={catalog} segments={segments} onClose={() => setEditing(null)} onSaved={() => router.refresh()} />}
    <p className="text-xs text-muted">Skipped today includes cancelled messages.</p>
  </div>;
}

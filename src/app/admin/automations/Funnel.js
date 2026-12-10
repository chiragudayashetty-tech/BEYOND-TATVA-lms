"use client";

import { useState } from "react";
import { useRouter } from "next/navigation";
import Link from "next/link";
import { describeRule } from "@/lib/custom-rules";
import { audienceDetails } from "./RuleContext";
import { MapPin, Zap, Users, MessageCircle, Layers } from "lucide-react";
import styles from "./JourneyMap.module.css";
import { Badge } from "@/components/ui";
import { duration, trigger } from "./ruleTiming";
import V3RuleEditor from "./V3RuleEditor";

const firstEvent = { lead: "workshop_completed", account: "account_created", learning: "module_unlocked", payment: "payment_initiated", paid: "payment_success", completed: "course_completed" };

const ops = { eq: "is", neq: "is not", gt: "is above", lt: "is below", gte: "is at least", lte: "is at most", empty: "is empty", not_empty: "has a value" };
const words = value => String(value ?? "").replaceAll("_", " ");

function condition(tree, catalog) {
  if (!tree) return "";
  const children = tree.any || tree.all;
  if (children) {
    const parts = children.map(child => condition(child, catalog)).filter(Boolean);
    return parts.length > 1 ? "(" + parts.join(tree.any ? " or " : " and ") + ")" : parts.join("");
  }
  if (!tree.field) return "";
  const field = catalog.fields.find(f => f.key === tree.field);
  const options = Array.isArray(field?.options) ? field.options : catalog[field?.options] || [];
  const display = value => {
    const match = options.find(x => String(x.value ?? x.id ?? x.key) === String(value));
    return match?.label || match?.name || match?.title || words(value);
  };
  const value = Array.isArray(tree.value) ? tree.value.map(display).join(" and ") : display(tree.value);
  return [field?.label || words(tree.field), tree.module != null && "Module " + tree.module, ops[tree.op] || words(tree.op), value].filter(Boolean).join(" ");
}

function versionsFor(rule, templates) {
  const base = templates.find(t => t.key === rule.template_key);
  if (!base) return [];
  if (!base.group_key || rule.engine !== "v3") return [base];
  return [base, ...templates.filter(t => t.key !== base.key && t.group_key === base.group_key)];
}

function routing(rule, versions) {
  if (rule.engine !== "v3") return [{ label: words(rule.recipient || "Configured recipient"), options: versions }];
  const englishFallback = versions.some(t => t.parent_english_ok);
  const paths = [];
  if (rule.recipient !== "parent") paths.push(["Student · English", "en"]);
  if (rule.recipient === "student") {
    paths.push([englishFallback ? "No student number → Parent · English" : "No student number → Parent · Kannada", englishFallback ? "en" : "kn"]);
  } else {
    paths.push(["Parent · Kannada", "kn"]);
  }
  return paths.map(([label, lang]) => {
    const possible = versions.filter(t => t.active && t.language === lang);
    const preferred = possible.find(t => t.key === rule.template_key);
    return { label, options: preferred ? [preferred] : possible };
  });
}

function Node({ icon: Icon, label, children }) {
  return <div className={styles.node}><div className={styles.nodeLabel}><Icon size={15} aria-hidden/>{label}</div>{children}</div>;
}

function RulePath({ rule, catalog, segments, templates, edit }) {
  const modern = rule.engine === "v3";
  const audience = segments.find(s => s.id === rule.segment_id);
  const versions = versionsFor(rule, templates);
  const filters = audienceDetails(audience, catalog);
  const checks = condition(rule.cond_tree, catalog);
  const stop = [condition(rule.stop_tree, catalog), rule.purpose === "conversion" && "Payment received",
    ...(rule.stop_when || []).map(words)].filter(Boolean);
  const timing = rule.timing || {};
  const mode = rule.archived_at ? "Archived" : modern ? rule.mode : rule.enabled ? (rule.test_only ? "Test" : "On") : "Off";
  const event = modern ? trigger(rule,catalog) : rule.custom ? describeRule(rule) : rule.description || "Built-in automation";
  return <article className={styles.path}>
    <header className={styles.ruleHeader}><strong>{rule.title}</strong>{rule.sent_7d != null && <small>{rule.sent_7d} sent this week</small>}<Badge tone={String(mode).toLowerCase() === "on" ? "success" : "neutral"}>{words(mode)}</Badge>
      {modern && !rule.archived_at ? <button className={styles.edit} onClick={() => edit(rule)}>Edit rule</button> : <Link className={styles.edit} href={rule.archived_at ? "?tab=auto&archived=1" : "?tab=auto"}>View rules</Link>}</header>
    <div className={styles.nodes}>
      <Node icon={Zap} label="Trigger"><b>{event}</b>
        {["after","before"].includes(timing.mode) && <p>{timing.minutes ? `${duration(timing.minutes)} ${timing.mode} the event` : "Right away"}</p>}
        {rule.run_at && <p>{new Date(rule.run_at).toLocaleString("en-IN",{timeZone:"Asia/Kolkata",dateStyle:"medium",timeStyle:"short"})} IST</p>}
        {rule.frequency && <p>{[words(rule.frequency), rule.max_sends && `up to ${rule.max_sends} sends`, rule.min_gap_minutes > 0 && `${duration(rule.min_gap_minutes)} apart`].filter(Boolean).join(" · ")}</p>}
      </Node>
      <Node icon={Users} label="Audience">
        <b>{audience ? <Link href={`?tab=audiences#audience-${audience.id}`}>{audience.name}</Link> : rule.segment_id ? "Saved audience unavailable" : "People matching the rule"}</b>
        {filters.map((f,i) => <p key={i}>{f}</p>)}{checks && <p>{checks}</p>}{stop.length > 0 && <p>Stop when {stop.join(" or ")}</p>}
      </Node>
      <Node icon={MessageCircle} label="Recipient & template">
        {routing(rule,versions).map(({label,options}) => <div className={styles.route} key={label}>
          <small>{label}</small>{options.length ? options.map(t => <details key={t.key}><summary>{t.title?.trim() || "Untitled template"}</summary><p>{[t.language,t.category,t.active ? "Enabled" : "Disabled"].filter(Boolean).join(" · ")}</p><p>{t.body || "No preview text saved."}</p><p>Campaign · {t.campaign || "Missing"}</p></details>) : <p>{!modern && rule.campaign ? `Campaign · ${rule.campaign}` : "No active matching template"}</p>}
        </div>)}
      </Node>
    </div>
  </article>;
}

export default function Funnel({ funnel, rules, legacy, catalog, segments, templates, studentView }) {
  const [editing, edit] = useState(null);
  const [stageKey, selectStage] = useState("");
  const [segment, selectSegment] = useState("");
  const [template, selectTemplate] = useState("");
  const [scope, selectScope] = useState(studentView ? "student" : "current");
  const router = useRouter();
  if (editing) return <V3RuleEditor rule={editing} catalog={catalog} segments={segments} onClose={() => edit(null)} onSaved={() => router.refresh()} />;
  const byKey = new Map(rules.map(r => [r.key,r]));
  const stages = [...funnel.stages, {key:"other", label:"Other events & schedules", rules:funnel.other || []}].map(stage => ({
    ...stage, rules:stage.rules.map(summary => ({...summary,...byKey.get(summary.key),engine:"v3"}))
  }));
  stages.push({key:"legacy",label:"Older automations & broadcasts",rules:legacy},
    {key:"archive",label:"Archived rules",rules:rules.filter(r=>r.archived_at)});
  const personEvents = new Set(catalog.events.filter(e => e.scope === "person").map(e=>e.kind));
  const filtered = stages.map((stage,index) => ({...stage,previous: funnel.stages[index - 1]?.people,rules:stage.rules.filter(rule =>
    (scope === "all" || !rule.archived_at) &&
    (scope !== "student" || (rule.mode === "on" && personEvents.has(rule.event_kind) && ["after","before"].includes(rule.timing?.mode))) &&
    (!segment || rule.segment_id === segment) &&
    (!template || versionsFor(rule,templates).some(t=>t.key === template))
  )}));
  if (scope === "student") {
    const eventOrder = new Map(catalog.events.map((event, i) => [event.kind, i]));
    const offset = r => (r.timing?.minutes || 0) * (r.timing?.mode === "before" ? -1 : 1);
    for (const stage of filtered) {
      stage.rules.sort((a,b) => eventOrder.get(a.event_kind) - eventOrder.get(b.event_kind) || offset(a) - offset(b));
    }
  }
  const selectedAudience = segments.find(s => s.id === segment);
  const selectedTemplate = templates.find(t => t.key === template);
  const visible = filtered.filter(stage => (!stageKey || stageKey === stage.key) && (stage.rules.length || (!segment && !template && scope !== "student" && stage.people != null)));
  return <section className={styles.canvas} aria-label="WhatsApp journey map">
    <header className={styles.toolbar}><div className={styles.heading}><Layers size={22}/><h2>Journey map</h2></div>
      <p>Follow each automation from its trigger to the message a student or parent can receive.</p>
      <div className={styles.controls}>
        <label>Show<select className="input" value={scope} onChange={e=>{selectScope(e.target.value);selectStage("");}}><option value="current">Current automations</option><option value="student">Live student journey</option><option value="all">Include archived</option></select></label>
        <label>Audience<select className="input" value={segment} onChange={e=>{selectSegment(e.target.value);selectStage("");}}><option value="">All audiences</option>{segments.map(s=><option value={s.id} key={s.id}>{s.name}</option>)}</select></label>
        <label>Template group<select className="input" value={template} onChange={e=>{selectTemplate(e.target.value);selectStage("");}}><option value="">All templates</option>{templates.map(t=><option value={t.key} key={t.key}>{t.title?.trim()} · {t.language}</option>)}</select></label>
      </div>
      {selectedAudience && <p className={styles.selection}><b>{selectedAudience.name}</b> · {audienceDetails(selectedAudience,catalog).join(" · ") || "No saved audience filters"} · <Link href={`?tab=audiences#audience-${selectedAudience.id}`}>Inspect audience</Link></p>}
      {selectedTemplate && <details className={styles.selection}><summary>{selectedTemplate.title?.trim()} · {selectedTemplate.active ? "Enabled" : "Disabled"}</summary>
        <p>{selectedTemplate.body || "No preview text saved."}</p><p>Campaign · {selectedTemplate.campaign || "Missing"}</p>
      </details>}
    </header>
    <nav className={styles.rail} aria-label="Journey stages"><button aria-pressed={!stageKey} onClick={()=>selectStage("")}>All stages</button>
      {filtered.filter(s=>s.people != null || s.rules.length).map(s=><button key={s.key} aria-pressed={s.key === stageKey} onClick={()=>selectStage(s.key)}>{s.label}</button>)}</nav>
    <div className={styles.board}>{visible.map(stage => <section key={stage.key} className={styles.stage}>
      <header><MapPin size={17}/><h3>{stage.label}</h3>{stage.people != null && <span>{stage.people} people overall{stage.previous > 0 && ` · ${Math.round(100 * stage.people / stage.previous)}% of previous stage`}</span>}<span>{stage.rules.length} {stage.rules.length === 1 ? "rule" : "rules"}</span></header>
      {stage.rules.map(rule=><RulePath key={rule.key} {...{rule,catalog,segments,templates,edit}}/>)}
      {!stage.rules.length && <div className={styles.empty}>No automation at this stage. {firstEvent[stage.key] && <button className="btn-secondary" onClick={()=>edit({event_kind:firstEvent[stage.key]})}>Add rule</button>}</div>}
    </section>)}
    {!visible.length && <p className={styles.empty}>No automation matches these selections.</p>}</div>
  </section>;
}

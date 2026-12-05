"use client";

import { useState } from "react";
import { useRouter } from "next/navigation";
import { Card, Badge } from "@/components/ui";
import V3RuleEditor from "./V3RuleEditor";

const firstEvent = { lead: "workshop_completed", account: "account_created", learning: "module_unlocked", payment: "payment_initiated", paid: "payment_success", completed: "course_completed" };
const weekdays = ["", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"];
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

function duration(minutes) {
  if (minutes >= 1440 && minutes % 1440 === 0) return minutes / 1440 + " d";
  if (minutes >= 60 && minutes % 60 === 0) return minutes / 60 + " h";
  return minutes + " min";
}

function trigger(rule, catalog) {
  const t = rule.timing || {};
  const p = rule.event_params || {};
  const time = rule.at_time?.slice(0, 5) || "";
  if (t.mode === "inactivity") return "No " + (t.what || "learning") + " for " + duration(t.minutes);
  if (t.mode === "once") return "Once · " + new Date(t.at).toLocaleString("en-IN", { timeZone: "Asia/Kolkata" }) + " IST";
  const schedule = { daily: "Every day", check: "Daily check", weekly: rule.days?.map(d => weekdays[d]).join(", "), monthly: "Monthly on day " + t.day };
  if (t.mode in schedule) return [schedule[t.mode], time, "IST"].filter(Boolean).join(" ");
  return [rule.event_label || catalog.events.find(e => e.kind === rule.event_kind)?.label || words(rule.event_kind),
    p.module != null && p.module !== "" && "Module " + p.module, p.pct != null && p.pct + "%", p.value].filter(v => v || v === 0).join(" · ");
}

const arrow = "mx-auto size-2 rotate-45 border-b-2 border-r-2 border-border sm:my-auto sm:-rotate-45";
function Branch({ rule, index, catalog, edit }) {
  const audience = catalog.segments?.find(s => s.id === rule.segment_id)?.name;
  const check = [audience, condition(rule.cond_tree, catalog)].filter(Boolean).join(" and ") || "Everyone";
  const stop = [condition(rule.stop_tree, catalog), rule.purpose === "conversion" && "paid"].filter(Boolean).join(" or ");
  const t = rule.timing || {};
  const wait = ["after","before"].includes(t.mode) && t.minutes ? words(t.mode) + " " + duration(t.minutes) : "Right away";
  const frequency = [words(rule.frequency), rule.max_sends && "up to " + rule.max_sends + " times", rule.min_gap_minutes > 0 && duration(rule.min_gap_minutes) + " apart"].filter(Boolean).join(" · ");
  return <div className={'min-w-0 space-y-2 rounded-xl border border-border p-3 ' + (rule.mode === "off" ? "opacity-75" : "")}>
    <button onClick={() => edit(rule)} className="flex min-h-11 w-full flex-wrap items-center gap-2 text-left">
      <strong className="break-all">{index + 1}. {rule.title}</strong>
      <Badge tone={{on:"success",test:"warning",off:"neutral"}[rule.mode]}>{words(rule.mode).toUpperCase()}</Badge>
      <span className="text-xs text-muted">{rule.sent_7d} sent in 7 days</span>
    </button>
    <div className="grid min-w-0 gap-2 text-sm sm:grid-cols-[1fr_auto_1fr_auto_2fr]">
      <div>Wait · {wait}</div><div aria-hidden className={arrow}/>
      <details className="min-w-0"><summary className="cursor-pointer truncate">Check · {check}</summary><p className="break-words">{check}</p></details>
      <div aria-hidden className={arrow}/><button className="min-w-0 break-words text-left" onClick={() => edit(rule)}>Send · {catalog.templates.find(x => x.key === rule.template_key)?.title || rule.template_key} → {words(rule.recipient)}<br/>{frequency}</button>
    </div>
    {stop && <p className="text-xs text-muted">Stops when {stop}</p>}
  </div>;
}

export default function Funnel({ funnel, rules, catalog }) {
  const [editing, edit] = useState(null);
  const router = useRouter();
  if (editing) return <V3RuleEditor rule={editing} catalog={catalog} onClose={() => edit(null)} onSaved={() => router.refresh()} />;
  const details = new Map(rules.map(rule => [rule.key, rule]));
  const max = Math.max(1, ...funnel.stages.map(s => s.people));
  return <div className="space-y-3">{[...funnel.stages, { key:"other", label:"Not tied to a step", rules:funnel.other }].map((stage, i) => {
    const groups = new Map();
    for (const item of stage.rules) {
      const rule = { ...details.get(item.key), ...item };
      const label = trigger(rule, catalog);
      if (!groups.has(label)) groups.set(label, []);
      groups.get(label).push(rule);
    }
    const prev = funnel.stages[i - 1]?.people;
    return <section key={stage.key}>
      {i > 0 && stage.key !== "other" && <div className="mb-2 flex items-center justify-center gap-2 text-xs text-muted"><span className="size-2 rotate-45 border-b-2 border-r-2"/>{stage.people} people · {prev ? Math.round(100 * stage.people / prev) + "% of previous stage" : "Previous stage had 0 people"}</div>}
      <Card title={stage.label}>
        {stage.people != null && <div className="mb-4 text-sm">{stage.people} people<div className="mt-1 h-2 rounded bg-surface-2"><div className="h-full min-w-1 rounded bg-primary" style={{width: 100 * stage.people / max + "%"}}/></div></div>}
        {[...groups].map(([label, branches]) => <div key={label} className="mb-3 grid gap-2 sm:grid-cols-[minmax(7rem,1fr)_auto_minmax(0,4fr)]"><strong className="rounded-lg bg-surface-2 p-3 text-sm">{label}</strong><div aria-hidden className={arrow}/><div className="min-w-0 space-y-2">{branches.map((rule,index) => <Branch key={rule.key} {...{rule,index,catalog,edit}}/>)}</div></div>)}
        {!groups.size && <div className="rounded-lg border border-dashed border-border p-3">No messages here yet {firstEvent[stage.key] && <button className="btn-secondary min-h-11" onClick={() => edit({event_kind:firstEvent[stage.key]})}>+ Add rule</button>}</div>}
      </Card>
    </section>;
  })}</div>;
}

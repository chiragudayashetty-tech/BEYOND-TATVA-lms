import Link from "next/link";
import { Badge, Card } from "@/components/ui";

function dateLabel(value) {
  return new Date(value).toLocaleDateString("en-GB", {day:"numeric", month:"short", year:"numeric", timeZone:"Asia/Kolkata"});
}

export function WaitingTime({ message }) {
  const due = message.next_try || message.due_at;
  const time = due && new Date(due).toLocaleString("en-IN", {
    timeZone: "Asia/Kolkata", day: "numeric", month: "short", hour: "numeric", minute: "2-digit",
  });
  const reason = message.wa_decisions?.[0]?.reason || message.error ||
    (message.status === "sending" ? "Sender is processing this message" : "Scheduled for sending");
  return <p className="w-full rounded-lg bg-surface-2 p-2 text-sm">
    Next attempt · {time ? `${time} IST` : "Time unavailable"} · {reason}
  </p>;
}

export function RuleContext({ rule, catalog, segments }) {
  const template = catalog.templates?.find((item) => item.key === rule.template_key);
  const versions = template?.group_key
    ? catalog.templates.filter(item => item.group_key === template.group_key)
    : template ? [template] : [];
  const mixed = new Set(versions.map(item => item.category)).size > 1;
  const audience = segments?.find((item) => item.id === rule.segment_id);
  const filters = audience?.filters || {};
  const details = [
    audience?.school && (catalog.schools?.find((s) => s.id === audience.school)?.name || "Selected school"),
    audience?.grade && `Grade ${audience.grade}`,
    audience?.stage && audience.stage !== "any" && ({ enrolled: "Has course access", not_enrolled: "No course access" }[audience.stage] || audience.stage),
    audience?.m0 && `Module 0: ${audience.m0}`,
    ...Object.entries(filters).map(([key, value]) => {
      if (key === "after") return `Registered on or after ${dateLabel(value)}`;
      if (key === "before") return `Registered on or before ${dateLabel(value)}`;
      if (key === "enrolled") return value === "yes" ? "Has course access" : "No course access";
      const field = catalog.filterFields?.find(item => item.key === key);
      const values = (Array.isArray(value) ? value : [value]).map(v =>
        field?.options?.find(option => String(option.value) === String(v))?.label || String(v).replaceAll("_", " "));
      return `${field?.label || key.replaceAll("_", " ")}: ${values.join(", ")}`;
    }),
  ].filter(Boolean);
  return <div className="space-y-1 text-sm">
    <div className="flex flex-wrap items-center gap-2"><span>{template?.title?.trim() || "Template unavailable"}</span>{mixed ? versions.map(item => <Badge key={item.key} tone={item.category === "marketing" ? "warning" : "neutral"}>{item.language} · {item.category}</Badge>) : <Badge tone={template?.category === "marketing" ? "warning" : "neutral"}>{template?.category || "Category unavailable"}</Badge>}</div>
    {rule.purpose === "service" && versions.some(item => item.category === "marketing") && <p className="text-warning">This service message uses the daily marketing allowance. WhatsApp can block it with error 131049.</p>}
    <p>Audience · {audience ? <Link className="inline-flex min-h-11 items-center text-primary underline" href={`/admin/automations?tab=audiences#audience-${audience.id}`}>{audience.name}</Link> : rule.segment_id ? "Audience unavailable" : "Everyone who matches the rule"} · {({student:"Student", parent:"Parent", both:"Student and parent"})[rule.recipient] || "Recipient"}</p>
    {details.length > 0 && <ul className="flex flex-wrap gap-2">{details.map((text,i) => <li key={i} className="rounded-lg bg-surface-2 px-2 py-1 text-muted">{text}</li>)}</ul>}
  </div>;
}

export function StudentJourney({ rules, catalog, segments }) {
  const steps = (catalog.events || []).filter(event => event.scope === "person").flatMap(event =>
    rules.filter(rule => rule.mode === "on" && !rule.archived_at && rule.event_kind === event.kind && ["after", "before"].includes(rule.timing?.mode))
      .sort((a, b) => offset(a) - offset(b)).map(rule => ({ event, rule })));
  return <Card title="What a new student gets">
    <p className="text-sm text-muted">Follow the events from sign-up onward. Each rule runs only when its event happens and the person matches. Sending limits can move the time.</p>
    {steps.length ? <ol className="mt-4 space-y-4">{steps.map(({ event, rule }) => <li key={rule.key} className="border-l-2 border-primary pl-4">
      <p className="text-sm text-muted">{event.label} · {offset(rule) === 0 ? "Right away" : `${Math.abs(offset(rule))} min ${rule.timing.mode}`}</p>
      <h3 className="my-1 font-semibold">{rule.title}</h3><RuleContext rule={rule} catalog={catalog} segments={segments} />
    </li>)}</ol> : <p className="mt-4">No student event rules are switched on.</p>}
  </Card>;
}

function offset(rule) {
  return (rule.timing?.minutes || 0) * (rule.timing?.mode === "before" ? -1 : 1);
}

export function SendingLimits({ settings }) {
  return <Card title="Sending limits" action={<Link className="btn-secondary min-h-11" href="/admin/automations?tab=settings">Settings</Link>}>
    {settings ? <ul className="grid gap-2 text-sm sm:grid-cols-2">
      <li><b>{settings.marketing_cap}</b> marketing messages per number each day</li>
      <li><b>{settings.utility_cap}</b> utility messages per number each day</li>
      <li><b>{settings.weekly_cap}</b> messages per number each week</li>
      <li>First 24 hours per new rule · <b>{settings.new_rule_cap || "No safety cap"}</b></li>
    </ul> : <p>Sending limits unavailable.</p>}
  </Card>;
}

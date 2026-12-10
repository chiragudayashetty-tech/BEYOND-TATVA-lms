import Link from "next/link";
import { Badge, Card } from "@/components/ui";

const dayKey = new Intl.DateTimeFormat("en-CA", { timeZone: "Asia/Kolkata" });
const shortDate = new Intl.DateTimeFormat("en-IN", { day: "numeric", month: "short", timeZone: "Asia/Kolkata" });
const time = new Intl.DateTimeFormat("en-IN", { hour: "numeric", minute: "2-digit", timeZone: "Asia/Kolkata" });
const colors = { sent: "bg-primary", failed: "bg-danger", skipped: "bg-slate-400" };
const dayMs = 86400000;

async function dailyTotals(db, midnight) {
  const today = Date.parse(midnight);
  const start = today - 13 * dayMs;
  const days = new Map(Array.from({ length: 14 }, (_, i) => {
    const date = new Date(start + i * dayMs);
    return [dayKey.format(date), { label: shortDate.format(date), sent: 0, failed: 0, skipped: 0 }];
  }));
  for (let offset = 0; ; offset += 500) {
    const { data, error } = await db.from("message_queue").select("created_at,status")
      .eq("test_send", false).in("status", Object.keys(colors)).gte("created_at", new Date(start).toISOString())
      .lt("created_at", new Date(today + dayMs).toISOString()).order("created_at").order("id").range(offset, offset + 499);
    if (error || !data) return null;
    for (const row of data) {
      const day = days.get(dayKey.format(new Date(row.created_at)));
      if (day && Object.hasOwn(colors, row.status)) day[row.status]++;
    }
    if (data.length < 500) return [...days.values()];
  }
}

function Volume({ days }) {
  if (!days) return <p role="alert">Message counts unavailable.</p>;
  const max = Math.max(...days.map(d => d.sent + d.failed + d.skipped));
  if (!max) return <p className="text-sm text-muted">No live messages in the last 14 days.</p>;
  return <figure>
    <figcaption className="mb-6 flex gap-4 text-xs text-muted">{Object.entries(colors).map(([key, color]) => <span key={key} className="flex items-center gap-1.5 capitalize"><i className={'size-2 rounded-full ' + color}/>{key}</span>)}</figcaption>
    <div className="flex h-32 items-end gap-1 border-b border-border sm:gap-2">{days.map(d => <div key={d.label} className="flex h-full flex-1 flex-col-reverse overflow-hidden" title={`${d.label}: ${d.sent} sent, ${d.failed} failed, ${d.skipped} skipped`}>
      {Object.entries(colors).map(([key,color]) => <span key={key} className={color} style={{ height: (100 * d[key] / max) + "%" }} />)}
    </div>)}</div>
    <div className="mt-2 flex justify-between text-xs text-muted"><span>{days[0].label}</span><span>{days[13].label}</span></div>
    <details><summary className="flex min-h-11 cursor-pointer items-center text-xs text-muted">Daily counts</summary><table className="w-full text-left text-sm"><thead><tr>{["Date","Sent","Failed","Skipped"].map(k=><th key={k}>{k}</th>)}</tr></thead><tbody>{days.map(d=><tr key={d.label}><th>{d.label}</th><td>{d.sent}</td><td>{d.failed}</td><td>{d.skipped}</td></tr>)}</tbody></table></details>
  </figure>;
}

function FunnelBars({ stages }) {
  if (!stages) return <p role="alert">Funnel unavailable.</p>;
  const max = Math.max(0, ...stages.map(s => s.people));
  if (!max) return <p className="text-sm text-muted">No people in the funnel yet.</p>;
  return <ol className="space-y-3">{stages.map((s,i) => <li key={s.key}>
    <div className="mb-1 flex items-baseline gap-2 text-sm"><span className="flex-1">{s.label}</span><b>{s.people}</b>{i > 0 && <small className="w-12 text-right text-muted" title="Share of previous stage">{stages[i-1].people ? Math.round(100*s.people/stages[i-1].people)+"%" : "—"}</small>}</div>
    <div className="h-1.5 rounded-full bg-surface-2"><div className="h-full rounded-full bg-primary" style={{width: (s.people/max*100)+"%"}} /></div>
  </li>)}</ol>;
}

function Timeline({ result, hours }) {
  const data = result.data;
  const items = [...(data?.scheduled || []), ...(data?.queued || [])].sort((a,b)=>Date.parse(a.at)-Date.parse(b.at));
  return <Card title={`Next ${hours} hours`}>
    <nav className="mb-3 flex gap-1" aria-label="Schedule window">{[12,24,48].map(h => <Link key={h} aria-current={hours === h ? "page" : undefined} className={hours === h ? "btn-primary" : "btn-secondary"} href={`?tab=overview&hours=${h}`}>{h} h</Link>)}</nav>
    {result.error || !data ? <p role="status">The sending schedule is unavailable.</p> : !items.length ? <p className="text-sm">Nothing queued or scheduled in this window.</p> : <ol className="max-h-96 divide-y divide-border overflow-y-auto">{items.map(item => <li key={item.id || item.rule_key+"-"+item.at} className="grid grid-cols-[5rem_1fr] gap-3 py-3 text-sm">
      <time dateTime={item.at} className="font-semibold">{time.format(new Date(item.at))}<small className="block font-normal text-muted">{shortDate.format(new Date(item.at))}</small></time>
      <div><b>{item.rule || "Message"}</b>{item.test && <Badge>Test</Badge>}{item.overdue && <Badge>Overdue</Badge>}{item.forecast && <Badge>Forecast</Badge>}<p>{item.template?.trim() || "Template unavailable"} · {item.id ? [item.name,item.phone].filter(Boolean).join(" · ") : `${item.people} eligible · ${recipient(item.recipient)}`}</p>{item.reason && <p className="text-muted">{item.reason}</p>}</div>
    </li>)}</ol>}
    {data?.truncated && <p role="status" className="mt-3 text-sm font-semibold">List shortened: showing {Math.min(data.shown_per_group, data.overdue_total)} of {data.overdue_total} overdue and {Math.min(data.shown_per_group, data.upcoming_total)} of {data.upcoming_total} upcoming messages. Upcoming messages are always included.</p>}
    <p className="mt-3 text-xs text-muted">Event messages (payment, login…) appear here once the event happens. All times are in India time.</p>
  </Card>;
}

function recipient(value) {
  return ({ student: "Student", parent: "Parent", both: "Student and parent" })[value] || "Recipient";
}

export default async function Overview({ db, hours }) {
  const now = new Date();
  const midnight = dayKey.format(now) + "T00:00:00+05:30";
  const weekStart = new Date(now.getTime() - 7 * dayMs).toISOString();
  const outcomeCount = (status, since) => db.from("message_queue").select("id", {count:"exact", head:true})
    .eq("test_send", false).eq("status", status).gte(status === "sent" ? "sent_at" : "claimed_at", since);
  const [days, waiting, health, settings, upcoming, funnel, rules, sentToday, failedToday, sentWeek, failedWeek] = await Promise.all([
    dailyTotals(db, midnight), db.from("message_queue").select("id",{count:"exact",head:true}).eq("test_send",false).in("status",["queued","sending"]),
    db.rpc("wa_health"), db.from("wa_settings").select("test_mode").maybeSingle(), db.rpc("wa_upcoming",{p_hours:hours}),
    db.rpc("wa_v3_funnel"), db.rpc("wa_v3_rules",{p_archived:true}),
    outcomeCount("sent", midnight), outcomeCount("failed", midnight), outcomeCount("sent", weekStart), outcomeCount("failed", weekStart),
  ]);
  const sent = sentWeek.count;
  const failed = failedWeek.count;
  const top = (rules.data || []).filter(r=>r.sent_7d>0).sort((a,b)=>b.sent_7d-a.sent_7d).slice(0,5);
  return <div className="space-y-5">
    <section aria-label="Sending health" className="card flex flex-wrap items-center gap-x-4 gap-y-2 px-5 py-3 text-sm">
      <Badge tone={health.error || !health.data || health.data.length ? "warning" : "success"}>{health.error || !health.data ? "Health unavailable" : health.data.length ? "Needs attention" : "All good"}</Badge>
      <span>{settings.data ? settings.data.test_mode ? "Test mode on" : "Live sending" : "Mode unavailable"}</span><span className="text-muted">Sender last run unavailable</span>
      {health.data?.length > 0 && <ul className="w-full list-disc pl-4">{health.data.map((h,i)=><li key={i}>{h.text}</li>)}</ul>}
    </section>
    <div className="grid grid-cols-2 gap-3 lg:grid-cols-4">{[
      ["Sent today",sentToday.count],["Failed today",failedToday.count],["Waiting",waiting.count],["Delivery rate · 7 days",sent != null && failed != null && sent+failed ? Math.round(100*sent/(sent+failed))+"%" : null]
    ].map(([label,value])=><div className="card p-4" key={label}><p className="text-sm text-muted">{label}</p><p className="mt-2 text-3xl font-semibold tabular-nums">{value ?? "—"}</p></div>)}</div>
    <div className="grid items-start gap-5 lg:grid-cols-2"><Card title="Message volume"><Volume days={days} /><p className="text-xs text-muted">Live messages by creation date · India time. Delivery rate counts sent out of sent and failed.</p></Card><Timeline result={upcoming} hours={hours} /></div>
    <div className="grid items-start gap-5 lg:grid-cols-2"><Card title="Student funnel" action={<Link className="btn-secondary" href="?tab=funnel">Explore</Link>}><FunnelBars stages={funnel.data?.stages}/></Card>
    <Card title="Top rules this week">{rules.error ? <p role="alert">Rule counts unavailable.</p> : top.length ? <ol className="space-y-3">{top.map(r=><li key={r.key}><div className="flex justify-between gap-2 text-sm"><span>{r.title}</span><b>{r.sent_7d} sent</b></div><div className="mt-1 h-1.5 rounded-full bg-surface-2"><div className="h-full rounded-full bg-primary" style={{width:r.sent_7d/top[0].sent_7d*100+"%"}} /></div></li>)}</ol> : <p className="text-sm text-muted">No rule has sent a live message this week.</p>}</Card></div>
  </div>;
}

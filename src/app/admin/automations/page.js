import Link from "next/link";
import { MessageCircle } from "lucide-react";
import Shell from "@/components/shell/Shell";
import { Badge, Card, Empty, PageTitle } from "@/components/ui";
import { requireAdmin } from "@/lib/supabase/server";
import { Retry, SendNow } from "./AutomationControls";
import Audiences from "./Audiences";
import Outreach from "./Outreach";
import Templates from "./Templates";
import Rules from "./Rules";
import V3Rules from "./V3Rules";
import { WaitingTime, StudentJourney } from "./RuleContext";
import V3DecisionLog from "./V3DecisionLog";
import Funnel from "./Funnel";
import V3Calendar from "./V3Calendar";
import V3Settings from "./V3Settings";


// Studio → WhatsApp. Templates are written and approved in AiSensy; here: which AiSensy campaign is which
// message, what is sent automatically, and what happened (sent / failed; delivered, read and replies stay in AiSensy).
export const metadata = { title: "WhatsApp · Studio · Beyond Tatva" };
export const dynamic = "force-dynamic";

const TABS = [["auto", "Rules"], ["journey", "Student journey"], ["messages", "Messages"], ["funnel", "Funnel"], ["broadcast", "Broadcast"], ["calendar", "Calendar"], ["audiences", "Audiences"], ["templates", "Templates"], ["settings", "Settings"]];
const STATUS = { sent: ["success", "Sent"], failed: ["danger", "Failed"], skipped: ["neutral", "Not sent"], optout: ["warning", "Opted out"], queued: ["warning", "Waiting"], sending: ["primary", "Sending"] };
const FILTERS = [["", "All"], ["sent", "Sent"], ["failed", "Failed"], ["optout", "Opted out"], ["waiting", "Waiting"], ["skipped", "Not sent"]];
const when = (iso) => (iso ? new Date(iso).toLocaleString("en-IN", { timeZone: "Asia/Kolkata", day: "numeric", month: "short", hour: "numeric", minute: "2-digit" }) : "");
const daysAgo = (d) => new Date(Date.now() - d * 86400_000).toISOString();
const maskPhone = (p) => (p ? `${p.slice(0, 3)} ••••• ${p.slice(-4)}` : "");

export default async function WhatsAppPage({ searchParams }) {
  const sp = await searchParams;
  const tab = ["rules","auto"].includes(sp?.tab) ? "auto" : sp?.tab === "history" ? "messages" : TABS.some(([t]) => t === sp?.tab) ? sp.tab : "auto";
  const filter = FILTERS.some(([f]) => f === sp?.status) ? sp.status : "";
  const showArchivedV3 = sp?.archived === "1";
  const { supabase } = await requireAdmin();
  const person = typeof sp?.person === "string" ? sp.person.trim().slice(0, 100) : "";
  const personPhone = tab === "messages" && /^[+\d\s().-]+$/.test(person) && person.replace(/\D/g, "").length >= 10;
  const page = Math.max(1, Math.min(100000, parseInt(sp?.page, 10) || 1));
  const historyParams = new URLSearchParams({ tab: "messages", status: filter, person,
    rule: sp?.rule || "", template: sp?.template || "", school: sp?.school || "" });
  const historyPage = number => `/admin/automations?${historyParams}&page=${number}`;
  let history = supabase.from("message_queue")
    .select("id, due_at, next_try, student_id, wa_decisions(reason), test_send, status, name, phone, error, provider_reply, created_at, sent_at, lead_id, attributes, template_key, wa_templates(title), automation_rules(title)")
    .eq("wa_decisions.outcome", "delayed")
    .order("id", { referencedTable: "wa_decisions", ascending: false }).limit(1, { referencedTable: "wa_decisions" })
    .order("created_at", { ascending: false }).order("id").range((page - 1) * 100, page * 100);
  if (person) {
    const digits = person.replace(/\D/g, "");
    if (digits && /^[+\d\s().-]+$/.test(person)) history = history.like("phone", `%${digits}%`);
    else history = history.ilike("name", `%${person.replace(/[\\%_*]/g, "\\$&")}%`);
  }
  if (filter === "waiting") history = history.in("status", ["queued", "sending"]);
  else if (filter === "optout") history = history.eq("status", "skipped").like("error", "Opted out%");
  else if (filter) history = history.eq("status", filter);
  if (sp?.rule) history = history.eq("rule_key", sp.rule);
  if (sp?.template) history = history.eq("template_key", sp.template);
  if (sp?.school) history = history.eq("attributes->>school", sp.school);
  const ruleList = tab === "auto"
    ? supabase.from("automation_rules")
        .select("*, waiting:message_queue(due_at,next_try,status,error,wa_decisions(reason))")
        .in("waiting.status", ["queued", "sending"])
        .eq("waiting.wa_decisions.outcome", "delayed")
        .order("due_at", { referencedTable: "waiting", ascending: true }).limit(1, { referencedTable: "waiting" })
        .order("id", { referencedTable: "waiting.wa_decisions", ascending: false }).limit(1, { referencedTable: "waiting.wa_decisions" })
    : supabase.from("automation_rules").select("*");
  const [{ data: messages, error: setupError }, { data: allRules }, { data: schools }, { data: week }, { data: rows, error: historyError }, { data: optin }] = await Promise.all([
    supabase.from("wa_templates").select("*").order("title"),
    ruleList.order("position"),
    ["audiences","auto","messages"].includes(tab) ? supabase.from("schools").select("id, name").order("name") : Promise.resolve({ data: [] }),
    supabase.from("message_queue").select("status, template_key").gte("created_at", daysAgo(7)).limit(5000),
    tab === "messages" ? history : Promise.resolve({ data: [] }),
    supabase.rpc("wa_optin_stats"),
  ]);
  const [{data:segments,error:audienceError},{data:settings,error:settingsError}] = await Promise.all([supabase.from("wa_segments").select("*").order("name"),supabase.from("wa_settings").select("*").maybeSingle()]);
  const { data: modules } = await supabase.from("chapters").select("id, position, title").eq("course_id", "ai-for-students").gte("position", 0).lte("position", 5).order("position");
  const customRules = (allRules ?? []).filter((r) => r.custom).sort((a, b) => (a.updated_at < b.updated_at ? 1 : -1));
  const opt = optin?.[0] ?? { opted_in: 0, opted_out: 0, opted_out_whatsapp: 0 };
  const notReady = Boolean(setupError || audienceError || settingsError);
  const count = (s, key) => (week ?? []).filter((m) => (Array.isArray(s) ? s.includes(m.status) : m.status === s) && (!key || m.template_key === key)).length;
  const { data: fillerCatalog, error: fillerError } = await supabase.rpc("wa_filler_catalog");
  const [{ data: v3Catalog, error: v3CatalogError }, { data: allV3Rules, error: v3RulesError }] = ["auto", "journey", "funnel", "templates", "settings", "calendar"].includes(tab) ? await Promise.all([
    supabase.rpc("wa_v3_catalog"),
    ["auto","journey","funnel"].includes(tab) ? supabase.rpc("wa_v3_rules", { p_archived: tab === "auto" && showArchivedV3 }) : Promise.resolve({ data: [], error: null }),
  ]) : [{ data: null, error: null }, { data: null, error: null }];
  const { data: filterFields } = ["auto", "journey"].includes(tab)
    ? await supabase.rpc("wa_filter_catalog") : { data: [] };
  const ruleCatalog = { ...v3Catalog, filterFields: filterFields || [] };
  const v3Rules = (allV3Rules || []).filter((rule) => showArchivedV3 ? Boolean(rule.archived_at) : !rule.archived_at);
  const { data: calendarEntries, error: calendarError } = tab === "calendar" ? await supabase.rpc("wa_calendar_list") : { data: [], error: null };
  const funnel = tab === "funnel" ? await supabase.rpc("wa_v3_funnel") : null;
  const today = new Intl.DateTimeFormat("en-CA", { timeZone: "Asia/Kolkata" }).format(new Date());
  const midnight = `${today}T00:00:00+05:30`;
  const [{ data: health, error: healthError }, ...todayCounts] = await Promise.all([
    supabase.rpc("wa_health"),
    ...[["sent"], ["failed"], ["queued", "sending"]].map(statuses =>
      supabase.from("message_queue").select("id", { count: "exact", head: true }).in("status", statuses).gte("created_at", midnight)),
  ]);
  const { data: personLog, error: personError } = personPhone
    ? await supabase.rpc("wa_v3_person", { p_query: person }) : { data: null, error: null };
  const waitingByRule = new Map((allRules || []).map(rule => [rule.key, rule.waiting?.[0]]));
  const active = (messages ?? []).filter((m) => m.active);

  return (
    <Shell roles={["admin"]}>
      <PageTitle title="WhatsApp" subtitle="Messages go out through AiSensy. Write and approve templates in AiSensy; link them here.">
        <SendNow />
      </PageTitle>

      {notReady && <p role="alert" className="mb-4 rounded-xl bg-warning-soft p-3 text-sm text-warning">WhatsApp setup could not be loaded. The Studio database update must be installed before these controls can be used.</p>}

      <Card className="mb-4" title="Sending status" action={<Badge tone={healthError || !health || health.length || notReady ? "warning" : "success"}>{healthError || !health || notReady ? "Status unavailable" : health.length ? "Needs attention" : "All good"}</Badge>}>
        <p className="text-sm font-medium">{settings ? settings.test_mode ? "Test mode on · Sends go to the saved test number." : "Test mode off · Live rules can message students and parents." : "Test mode unavailable"}</p>
        {health?.length > 0 && <ul className="mt-2 list-disc pl-5 text-sm text-warning">{health.map((issue, i) => <li key={i}>{issue.text}</li>)}</ul>}
        <p className="mt-3 text-xs text-muted">Messages created today · India time</p>
        <div className="mt-1 flex flex-wrap gap-x-5">{["Sent", "Failed", "Waiting"].map((label, i) => <Link key={label} className="inline-flex min-h-11 items-center gap-1 text-sm" href={`/admin/automations?tab=messages&status=${label.toLowerCase()}`}><b>{todayCounts[i].count ?? "—"}</b> {label}</Link>)}</div>
      </Card>
      <details className="mb-4"><summary className="flex min-h-11 cursor-pointer items-center text-sm font-semibold">Past week and contact permissions</summary>
      <p className="my-2 text-sm">{count("sent")} sent · {count("failed")} failed · {count(["queued", "sending"])} waiting · {count("skipped")} skipped</p>
      <Card className="mb-4" title="Opt-in / opt-out">
        <div className="grid grid-cols-3 gap-3 text-center">
          <div><p className="text-2xl font-semibold text-success">{opt.opted_in}</p><p className="text-xs text-muted">Can message</p></div>
          <div><p className="text-2xl font-semibold text-danger">{opt.opted_out}</p><p className="text-xs text-muted">Do not contact</p></div>
          <div><p className="text-2xl font-semibold text-warning">{opt.opted_out_whatsapp}</p><p className="text-xs text-muted">Said STOP on WhatsApp</p></div>
        </div>
        <p className="mt-3 text-xs text-muted">Do not contact = ticked in the sheet or Studio, or caught when AiSensy refused a message because the parent opted out. Those leads are marked automatically. Opted back in (START)? Untick Do not contact in the sheet.</p>
      </Card>

      </details>
      <nav className="mb-4 flex flex-wrap gap-2" aria-label="WhatsApp screens">
        {TABS.map(([id, label]) => (
          <Link key={id} href={`/admin/automations?tab=${id}`} aria-current={tab === id ? "page" : undefined}
            className={`${tab === id ? "btn-primary" : "btn-secondary"} min-h-11`}>{label}</Link>
        ))}
      </nav>

      {tab === "journey" && (v3CatalogError || v3RulesError ? <Card title="Student journey unavailable">Refresh to try again.</Card> : <StudentJourney rules={allV3Rules || []} catalog={ruleCatalog} segments={segments} />)}
      {tab === "funnel" && (funnel.error || !funnel.data || v3RulesError || v3CatalogError
        ? <Card title="Funnel unavailable">Refresh the page to try again.</Card>
        : <Funnel funnel={funnel.data} rules={allV3Rules} catalog={v3Catalog} />)}
      {tab === "audiences" && <Audiences segments={segments || []} />}
      {tab === "broadcast" && (settings ? <Outreach tab={tab} segments={segments || []} settings={settings} schools={schools || []} messages={active} broadcasts={customRules.filter(r=>r.segment_id)} configured={Boolean(process.env.AISENSY_API_KEY)} /> : <Card title="Setup required">Apply the WhatsApp Studio database update to use this tab.</Card>)}
      {tab === "calendar" && (v3CatalogError || calendarError ? <Card title="WhatsApp calendar unavailable">Install the WhatsApp v3 calendar update and try again.</Card> : <V3Calendar entries={calendarEntries || []} schools={v3Catalog?.schools || []} />)}
      {tab === "templates" && <>
        <Templates messages={messages ?? []} catalog={Array.isArray(fillerCatalog) ? fillerCatalog : []} catalogReady={!fillerError && Array.isArray(fillerCatalog)} v3Ready={!v3CatalogError} />
      </>}
      {tab === "settings" && (v3CatalogError ? <Card title="WhatsApp v3 setup required">Install the WhatsApp Studio v3 database update before changing these settings.</Card> : <V3Settings settings={v3Catalog?.settings} schools={v3Catalog?.schools || []} />)}

      {tab === "auto" && <>
        {v3CatalogError || v3RulesError
          ? <Card title="WhatsApp v3 setup required">Install the WhatsApp Studio v3 database update before using this rule list.</Card>
          : <V3Rules settings={v3Catalog?.settings} segments={segments} rules={v3Rules.map(rule => ({ ...rule, waitingMessage: waitingByRule.get(rule.key) }))} catalog={ruleCatalog} archived={showArchivedV3} />}
        <details className="mt-4"><summary className="flex min-h-11 cursor-pointer items-center text-sm font-semibold">Older automation rules</summary><div className="mt-3"><Rules rules={(allRules || []).filter((rule) => rule.engine !== "v3")} templates={messages || []} audiences={segments || []} modules={modules || []} /></div></details>
      </>}

      {tab === "messages" && (
        <Card pad={false} title="Messages">
          <form className="grid gap-3 px-4 pb-4 sm:grid-cols-4">
            <label className="label sm:col-span-4">Find a person<input className="input min-h-11" name="person" defaultValue={person} placeholder="Phone number or name" maxLength={100} /></label>
            <input type="hidden" name="tab" value="messages"/>
            <input type="hidden" name="status" value={filter}/>
            <label className="label">Automation<select className="input" name="rule" defaultValue={sp?.rule || ""}><option value="">All automations</option>{(allRules || []).map(r=><option key={r.key} value={r.key}>{r.title}</option>)}</select></label>
            <label className="label">Template<select className="input" name="template" defaultValue={sp?.template || ""}><option value="">All templates</option>{(messages || []).map(m=><option key={m.key} value={m.key}>{m.title}</option>)}</select></label>
            <label className="label">School<select className="input" name="school" defaultValue={sp?.school || ""}><option value="">All schools</option>{(schools || []).map(s=><option key={s.id} value={s.name}>{s.name}</option>)}</select></label>
            <button className="btn-secondary self-end">Filter history</button>
          </form>
          <div className="flex flex-wrap gap-2 px-4 pb-3">
            {FILTERS.map(([f, label]) => (
              <Link key={f} href={`/admin/automations?${new URLSearchParams({tab:"messages",status:f,person,rule:sp?.rule || "",template:sp?.template || "",school:sp?.school || ""})}`} className={`${filter === f ? "btn-primary" : "btn-secondary"} min-h-11 px-3 py-1 text-sm`}>{label}</Link>
            ))}
          </div>
          {personPhone && <div className="px-4 pb-4">
            {personError ? <p role="alert" className="text-sm text-danger">Could not look up this number. Check it has 10 digits.</p>
              : <div className="rounded-xl border border-border p-3">
                <p className="text-sm font-semibold">Everything the rules decided for {personLog?.phone}</p>
                {!personLog?.decisions?.length ? <p className="mt-1 text-sm text-muted">No rule has looked at this number yet.</p>
                  : <ul className="mt-2 space-y-2">{personLog.decisions.slice(0, 50).map((d, i) => <li key={i} className="text-sm">
                    <Badge tone={{ sent: "success", queued: "warning", delayed: "warning", skipped: "neutral", failed: "danger" }[d.outcome] || "neutral"}>{d.outcome}</Badge>{" "}
                    <span className="font-medium">{d.rule || d.rule_key}</span> · <span className="text-muted">{when(d.at)}</span>
                    {d.reason && <span className="block text-muted">{d.reason}</span>}</li>)}</ul>}
              </div>}
          </div>}
          {historyError ? <p role="alert" className="p-4">Message history could not load. Refresh to try again.</p> : !rows?.length ? <Empty icon={MessageCircle} title="Nothing here yet" body="No queued messages match these filters. Open the rule’s decision log to check for people skipped before queuing." /> : (
            <ul className="divide-y divide-border">
              {rows.slice(0, 100).map((m, index, list) => {
                const firstForPerson = list.findIndex((x) => (x.student_id || x.lead_id) === (m.student_id || m.lead_id)) === index;
                const [tone, label] = STATUS[m.status === "skipped" && m.error?.startsWith("Opted out") ? "optout" : m.status] ?? ["neutral", m.status];
                return (
                  <li key={m.id} className="flex flex-wrap items-center gap-2 px-4 py-3 text-sm">
                    <Badge tone={tone}>{m.test_send ? "Test · " : ""}{label}</Badge>
                    <span className="font-medium">{m.wa_templates?.title ?? m.automation_rules?.title}</span>
                    <span className="text-muted">→ {m.lead_id ? <Link className="underline" href={`/admin/pipeline/lead/${m.lead_id}`}>{m.name || "—"}</Link> : m.name || "—"}
                      {m.attributes?.school ? ` (${m.attributes.school})` : ""} · {maskPhone(m.phone)}</span>
                    <span className="ml-auto text-xs text-muted">{when(m.sent_at || m.created_at)}</span>
                    {["queued", "sending"].includes(m.status) && <WaitingTime message={m} />}
                    {person && !personPhone && firstForPerson && (m.student_id || m.lead_id) && <div className="w-full"><V3DecisionLog student={m.student_id} lead={m.student_id ? null : m.lead_id} /></div>}
                    {m.error && <span className="w-full text-xs text-danger">{m.error}</span>}
                    {m.provider_reply && <details className="w-full text-xs text-muted"><summary>Sending service response</summary><p className="break-all">{m.provider_reply}</p></details>}
                    {(m.status === "failed" || (m.status === "skipped" && m.error !== "Do not contact" && !m.error?.startsWith("Opted out"))) && <Retry id={m.id} />}
                  </li>
                );
              })}
            </ul>
          )}
          <nav aria-label="Message history pages" className="flex flex-wrap gap-2 px-4">
            {page > 1 && <Link className="btn-secondary" href={historyPage(page - 1)}>Newer messages</Link>}
            {rows?.length > 100 && <Link className="btn-secondary" href={historyPage(page + 1)}>Older messages</Link>}
          </nav>
          <p className="px-4 py-3 text-xs text-muted">Showing up to 100 matching queue entries per page. For skips before queuing, open the decision log. Delivered, read and replies: AiSensy → Campaigns (report) and Chats.</p>
        </Card>
      )}
    </Shell>
  );
}

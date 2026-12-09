import Link from "next/link";
import { CopyCheck, Download, Filter, Merge, Trash2 } from "lucide-react";
import Shell from "@/components/shell/Shell";
import { Badge, Card, Empty, PageTitle } from "@/components/ui";
import { COURSE_ID } from "@/lib/catalog";
import { STAGES, STALL_HOURS } from "@/lib/pipeline";
import { OUTCOMES, applyFilters, classSections, facets, filterQuery, groupBySchool, parseFilters, schoolOf, sortRows } from "@/lib/crm";
import { todayIST } from "@/lib/outreach";
import { adminPage } from "@/lib/supabase/server";
import { fetchAll } from "@/lib/fetch-all";
import { NotesButton } from "./CrmNotes";
import { ClearLeadsButton, DeleteLeadButton, LinkLeadButton, TestAccountButton } from "./LeadActions";
import AddLeads from "./AddLeads";
import BulkBar from "./BulkBar";
import SendWhatsApp from "@/components/whatsapp/SendWhatsApp";
import PersonLink from "../PersonLink";

export const metadata = { title: "Pipeline · Studio · Beyond Tatva" };

const date = (t) => (t ? new Date(t).toLocaleString("en-IN", { day: "numeric", month: "short", hour: "numeric", minute: "2-digit", timeZone: "Asia/Kolkata" }) : null);
const mins = (s) => `${Math.round((s ?? 0) / 60)} min`;
// Closed = lost or do not contact. Won is only for paid students, who live on the Bought tab (never Closed).
const isClosed = (r) => r.outcome === "lost" || r.outcome === "dnc";

// School → status → rows, keeping the sorted order inside each group. Schools with most rows first.
// byClass: the Closed tab splits each school by class instead of status.
function groupRows(rows, byClass = false) {
  const schools = new Map();
  for (const r of rows) {
    const school = schoolOf(r), status = byClass ? (r.grade ? `Class ${r.grade}` : "Class not given") : String(r.status ?? "").trim() || "No status yet";
    if (!schools.has(school)) schools.set(school, new Map());
    const st = schools.get(school);
    st.set(status, [...(st.get(status) ?? []), r]);
  }
  return [...schools.entries()].map(([school, st]) => ({ school, total: [...st.values()].reduce((n, x) => n + x.length, 0), statuses: [...st.entries()] }))
    .sort((a, b) => b.total - a.total || a.school.localeCompare(b.school));
}

export default async function PipelinePage({ searchParams }) {
  const sp = await searchParams;
  const { stage: stageParam, stalled, view: viewParam, followups, tab: tabParam } = sp;
  const tab = ["closed", "bought", "test", "conv"].includes(tabParam) ? tabParam : "open";
  const f = parseFilters(sp);
  const today = todayIST();
  const view = viewParam === "schools" ? "schools" : "parents";
  const stage = STAGES.find((s) => String(s.id) === stageParam)?.id ?? null;
  // admin_pipeline_all = every row as one JSON value (no 1,000-row cut); notes are read in full too.
  const { raw, error, notes, templates, waiting, merged, schoolList } = await adminPage(async (supabase) => {
    const [{ data: raw, error }, { data: notes }, { data: templates }, { data: waiting }, { data: merged }, { data: schoolList }] = await Promise.all([
      supabase.rpc("admin_pipeline_all", { p_course: COURSE_ID, p_stall_hours: STALL_HOURS }),
      fetchAll((a, b) => supabase.from("crm_notes").select("*").order("created_at", { ascending: false }).order("id").range(a, b)),
      supabase.from("wa_templates").select("key, title, language, category, params, body, active").order("key"),
      supabase.from("purchases").select("phone, created_at").eq("status", "pending").eq("course_id", COURSE_ID),
      // Accounts merged into another (Merged & siblings): hidden here, the main account stands for them.
      supabase.from("profiles").select("id").not("duplicate_of", "is", null),
      supabase.from("schools").select("id, name").order("name"),
    ]);
    return { raw, error, notes, templates, waiting, merged, schoolList };
  });
  // Paid (e.g. on /pay) but not signed in yet: the payment waits on their phone and gives no access, so
  // admin_pipeline still says "Lead". Show them as Bought with a "Paid · not signed in yet" note to follow up.
  const ten = (p) => String(p || "").replace(/\D/g, "").slice(-10);
  const paidAt = new Map((waiting ?? []).map((w) => [ten(w.phone), w.created_at]));
  const mergedIds = new Set((merged ?? []).map((m) => m.id));
  const data = (raw ?? []).filter((r) => !mergedIds.has(r.student_id)).map((r) => {
    const at = r.stage < 5 && !r.student_id && paidAt.get(ten(r.phone));
    return at ? { ...r, stage: 5, outcome: "won", bought_at: at, paid_waiting: true } : r;
  });
  const byPerson = new Map();
  // A note may carry a student id, a lead id or both; index it under each so it follows the person after sign-up.
  for (const note of notes ?? []) {
    for (const key of [note.student_id, note.lead_id]) if (key) byPerson.set(key, [...(byPerson.get(key) ?? []), note]);
  }
  const notesFor = (r) => [...new Set([...(byPerson.get(r.student_id) ?? []), ...(byPerson.get(r.lead_id) ?? [])])];
  const now = new Date();
  const isDue = (r) => notesFor(r).some((n) => !n.done_at && n.follow_up_at && new Date(n.follow_up_at) <= now);
  // School enquiries (principals from the /schools form) are counted apart from parents and students.
  // Test accounts live on their own tab and never count in Open/Closed or the stage cards.
  const inView = (data ?? []).filter((r) => (view === "schools") === (r.source === "schools"));
  const testRows = inView.filter((r) => r.is_test);
  const everyone = tab === "test" ? testRows : inView.filter((r) => !r.is_test);
  const choices = facets(everyone);
  // School / class / section / status / source / siblings / due / search (src/lib/crm.js). Stage cards count after these.
  const filteredAll = applyFilters(everyone, f, today, isDue);
  const realFiltered = tab === "test" ? applyFilters(inView.filter((r) => !r.is_test), f, today, isDue) : filteredAll;
  // Tabs: Open, Closed (lost / do not contact), Bought (won) (has the course, stage 5), Test accounts.
  // Bought = has the course (stage 5) or marked won by hand (Pipeline → Move to → Bought).
  const isBought = (r) => r.stage === 5 || r.outcome === "won";
  // Won by hand but no account: likely a paid child whose form phone didn't match (shows twice). Offer the
  // paid accounts that have no lead yet, to link it by hand.
  const unlinkedAccounts = (data ?? []).filter((r) => r.student_id && r.stage === 5 && !r.lead_id && !r.is_test)
    .map((r) => ({ id: r.student_id, label: [r.name, r.phone && `…${String(r.phone).slice(-4)}`].filter(Boolean).join(" · ") }))
    .sort((a, b) => a.label.localeCompare(b.label));
  const notBought = realFiltered.filter((r) => !isBought(r));
  const openCount = notBought.filter((r) => !isClosed(r)).length, closedCount = notBought.length - openCount;
  const boughtCount = realFiltered.length - notBought.length;
  // Open / Closed tabs (closed = lost or do not contact; paid = won, Bought tab only). A status filter picks its own tab.
  // Status "Won" means paid, so it shows the Bought list.
  // Conversions (group by school only): open + closed + bought together, so each school's rate is real.
  const conv = tab === "conv";
  const all = tab === "test" ? filteredAll : conv ? realFiltered : tab === "bought" || f.outcome === "won" ? filteredAll.filter(isBought)
    : (f.outcome ? filteredAll : filteredAll.filter((r) => isClosed(r) === (tab === "closed"))).filter((r) => !isBought(r));
  const rows = sortRows(all.filter((r) => (stage ? r.stage === stage : true) && (stalled ? r.stalled : true) && (followups ? isDue(r) : true)));
  const bySchool = (conv || f.group === "school") && !f.school ? groupBySchool(all) : null;
  const breakdown = f.school ? classSections(all) : null;
  const filtered = Boolean(filterQuery({ ...f, group: null }));
  const count = (id) => all.filter((r) => r.stage === id).length;
  const stalledCount = all.filter((r) => r.stalled).length;
  const dueCount = all.filter(isDue).length;
  const href = (q, change = {}) => {
    const qs = [view === "schools" && "view=schools", tab !== "open" && `tab=${tab}`, filterQuery(f, change), q].filter(Boolean).join("&");
    return `/admin/pipeline${qs ? `?${qs}` : ""}`;
  };

  return (
    <Shell roles={["admin"]}>
      <PageTitle title="Pipeline" subtitle="Everyone from lead to paid, one row per student (siblings separate). Filter by school, class, section or status, or group by school.">
        <a href={`/admin/pipeline/export?view=${view}${stage ? `&stage=${stage}` : ""}${filterQuery(f) ? `&${filterQuery(f)}` : ""}`} className="btn-secondary"><Download size={16} /> Export CSV</a>
        <Link href="/admin/pipeline/duplicates" className="btn-secondary"><CopyCheck size={16} /> Duplicates</Link>
        <Link href="/admin/pipeline/trash" className="btn-secondary"><Trash2 size={16} /> Trash</Link>
        <Link href="/admin/pipeline/merged" className="btn-secondary"><Merge size={16} /> Merged &amp; siblings</Link>
        <ClearLeadsButton source={view === "schools" ? "schools" : null} label={view === "schools" ? "Clear school enquiries" : "Clear all leads"} />
      </PageTitle>

      {error && <p role="alert" className="mb-4 rounded-xl bg-danger-soft p-3 text-sm text-danger">Couldn&apos;t load the pipeline: {error.message}</p>}

      <AddLeads />

      <div className="mb-4 flex gap-2" role="tablist">
        {[["parents", "Parents & students", ""], ["schools", "School enquiries", "view=schools"]].map(([id, label, q]) => (
          <Link key={id} href={`/admin/pipeline${q ? `?${q}` : ""}`} role="tab" aria-selected={view === id}
            className={view === id ? "btn-primary" : "btn-secondary"}>{label}</Link>
        ))}
      </div>
      <form method="get" action="/admin/pipeline" className="card mb-4 grid grid-cols-2 gap-3 p-4 sm:grid-cols-3 lg:grid-cols-6" aria-label="Filters">
        {view === "schools" && <input type="hidden" name="view" value="schools" />}
        {f.group && <input type="hidden" name="group" value={f.group} />}
        {tab !== "open" && <input type="hidden" name="tab" value={tab} />}
        <label className="col-span-2 sm:col-span-3 lg:col-span-2"><span className="label">School</span>
          <select name="school" defaultValue={f.school ?? ""} className="input"><option value="">All schools</option>{[...(f.school && !choices.schools.some((x) => x.toLowerCase() === f.school.toLowerCase()) ? [f.school] : []), ...choices.schools].map((x) => <option key={x}>{x}</option>)}</select></label>
        <label><span className="label">Class</span>
          <select name="class" defaultValue={f.grade ?? ""} className="input"><option value="">All</option>{choices.grades.map((x) => <option key={x} value={x}>{x}</option>)}</select></label>
        <label><span className="label">Section</span>
          <select name="section" defaultValue={f.section ?? ""} className="input"><option value="">All</option>{choices.sections.map((x) => <option key={x}>{x}</option>)}</select></label>
        <label><span className="label">Status</span>
          <select name="status" defaultValue={f.outcome ?? ""} className="input"><option value="">All</option>{OUTCOMES.map((o) => <option key={o.id} value={o.id}>{o.label}</option>)}</select></label>
        <label><span className="label">Source</span>
          <select name="source" defaultValue={f.source ?? ""} className="input"><option value="">All</option>{choices.sources.map((x) => <option key={x}>{x}</option>)}</select></label>
        <label className="col-span-2 sm:col-span-3 lg:col-span-2"><span className="label">Search</span>
          <input name="q" defaultValue={f.q ?? ""} className="input" placeholder="Name or phone" /></label>
        <label className="flex min-h-11 items-center gap-2 text-sm"><input type="checkbox" name="siblings" value="1" defaultChecked={f.siblings} className="h-5 w-5" /> Siblings only</label>
        <label className="flex min-h-11 items-center gap-2 text-sm"><input type="checkbox" name="due" value="1" defaultChecked={f.due} className="h-5 w-5" /> Due today / overdue</label>
        <div className="col-span-2 flex flex-wrap items-center gap-2 sm:col-span-3 lg:col-span-2">
          <button className="btn-primary min-h-11"><Filter size={16} /> Apply</button>
          {filtered && <Link href={view === "schools" ? "/admin/pipeline?view=schools" : "/admin/pipeline"} className="btn-secondary min-h-11">Clear</Link>}
        </div>
      </form>

      {(!f.outcome || tab === "test") && (
        <div className="mb-4 flex flex-wrap gap-2" role="tablist" aria-label="Open, closed or bought">
          {[["open", `Open (${openCount})`], ["closed", `Closed (${closedCount})`], ["bought", `Bought (${boughtCount})`], ["test", `Test accounts (${testRows.length})`],
            ...(f.group === "school" || conv ? [["conv", "Conversions"]] : [])].map(([id, label]) => (
            <Link key={id} role="tab" aria-selected={tab === id} className={`${tab === id ? "btn-primary" : "btn-secondary"} min-h-11`}
              href={`/admin/pipeline?${[view === "schools" && "view=schools", id !== "open" && `tab=${id}`, filterQuery(f)].filter(Boolean).join("&")}`}>{label}</Link>
          ))}
        </div>
      )}

      <div className="mb-4 flex flex-wrap gap-2">
        <Link href={href(followups ? "" : "followups=1")} className="btn-secondary min-h-11">Follow-ups due ({dueCount}){followups ? " · Show all" : ""}</Link>
        <Link href={href("", { group: f.group ? null : "school", school: null })} className={`${f.group ? "btn-primary" : "btn-secondary"} min-h-11`}>Group by school</Link>
      </div>
      {/* WhatsApp everyone in the current filter (do-not-contact rows are left out; max 500 per send). */}
      {(() => {
        const targets = rows.filter((r) => !r.do_not_contact && r.outcome !== "do_not_contact").slice(0, 500).map((r) => ({ lead_id: r.lead_id, student_id: r.student_id }));
        return !conv && targets.length > 0 && (
          <div className="mb-4"><SendWhatsApp templates={templates ?? []} targets={targets} label={`WhatsApp these ${targets.length}`} /></div>
        );
      })()}

      {bySchool && (
        <div className="mb-6 grid gap-3 sm:grid-cols-2 lg:grid-cols-3">
          {bySchool.map((g) => (
            <Link key={g.school} href={href("", { school: g.school, group: null })} className="card p-4 transition hover:bg-surface-2">
              <div className="font-semibold">{g.school}</div>
              <div className="mt-1 text-2xl font-semibold">{g.total} <span className="text-sm font-normal text-muted">leads</span></div>
              <div className="mt-1 text-xs text-muted">{g.open} open · {g.won} bought · {g.lost} lost{g.dnc ? ` · ${g.dnc} do not contact` : ""}</div>
              {conv && <div className="mt-1 text-xs font-medium text-success">{Math.round(g.conversion * 1000) / 10}% converted ({g.won} of {g.total})</div>}
            </Link>
          ))}
        </div>
      )}

      {breakdown && breakdown.length > 0 && (
        <Card title={`${f.school}: by class and section`} className="mb-6" pad={false}>
          <div className="overflow-x-auto">
            <table className="w-full text-sm">
              <thead><tr className="text-left text-xs text-muted"><th className="px-4 py-2">Class</th><th className="px-4 py-2">Section</th><th className="px-4 py-2">Leads</th><th className="px-4 py-2">Open</th><th className="px-4 py-2">Won</th><th className="px-4 py-2">Lost</th>{conv && <th className="px-4 py-2">Conv.</th>}</tr></thead>
              <tbody className="divide-y divide-border border-t border-border">
                {breakdown.map((b) => (
                  <tr key={`${b.grade}-${b.section}`}>
                    <td className="px-4 py-2"><Link className="text-primary underline" href={href("", { grade: Number(b.grade) || null, section: null })}>{b.grade}</Link></td>
                    <td className="px-4 py-2"><Link className="text-primary underline" href={href("", { grade: Number(b.grade) || null, section: b.section === "–" ? null : b.section })}>{b.section}</Link></td>
                    <td className="px-4 py-2">{b.total}</td><td className="px-4 py-2">{b.open}</td><td className="px-4 py-2">{b.won}</td><td className="px-4 py-2">{b.lost + b.dnc}</td>
                    {conv && <td className="px-4 py-2">{Math.round(b.conversion * 1000) / 10}%</td>}
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        </Card>
      )}

      {tab !== "bought" && !conv && <div className="mb-6 grid grid-cols-2 gap-3 sm:grid-cols-4">
        {STAGES.filter((s) => s.id !== 5).map((s) => (
          <Link key={s.id} href={href(stage === s.id ? "" : `stage=${s.id}`)}
            className={`card p-4 transition hover:bg-surface-2 ${stage === s.id ? "ring-4 ring-primary/20 border-primary" : ""}`}>
            <div className="text-xs text-muted">{s.id}. {s.label}</div>
            <div className="mt-1 text-2xl font-semibold">{count(s.id)}</div>
            <div className="mt-1 text-xs text-subtle">{s.body}</div>
          </Link>
        ))}
      </div>}

      {!conv && <Card pad={false}
        title={`${tab === "bought" ? "Bought" : stage ? STAGES[stage - 1].label : "Everyone"}${stalled ? " · stopped" : ""} (${rows.length})`}
        action={
          <Link href={href(stalled ? (stage ? `stage=${stage}` : "") : `stalled=1${stage ? `&stage=${stage}` : ""}`)} className="inline-flex min-h-11 items-center gap-1 text-xs text-primary">
            <Filter size={14} /> {stalled ? "Show all" : `Stopped watching > ${STALL_HOURS}h (${stalledCount})`}
          </Link>
        }>
        {rows.length === 0 ? (
          <div className="p-5"><Empty icon={Filter} title={filtered ? "No one matches these filters" : "Nobody here yet"} body={filtered ? "Change or clear the filters." : "Website leads appear once the website sends them to the LMS. Students appear when they sign in."} /></div>
        ) : (
          <div className="border-t border-border">
            {groupRows(rows.slice(0, 500), tab === "closed").map((g) => (
              <details key={g.school} open={tab !== "closed"} className="border-b border-border last:border-0">
                <summary className="flex min-h-11 cursor-pointer items-center justify-between gap-2 bg-surface-2 px-5 py-2 font-semibold">
                  <span>{g.school}</span><span className="text-xs font-normal text-muted">{g.total}</span>
                </summary>
                {g.statuses.map(([status, list]) => (
                  <details key={status} open={tab !== "closed"}>
                    <summary className="min-h-11 cursor-pointer px-5 pb-1 pt-3 text-xs font-semibold uppercase tracking-wide text-muted">{status} · {list.length}</summary>
                    <ul className="divide-y divide-border">
                {list.map((r) => (
                  <li key={r.student_id ?? r.lead_id} className="flex flex-wrap items-start gap-3 px-5 py-3 text-sm">
                    <label className="-m-2 flex min-h-11 min-w-11 cursor-pointer items-start justify-center p-2">
                      <input type="checkbox" className="bulk-sel mt-0.5 h-5 w-5" aria-label={`Select ${r.name}`}
                        data-item={JSON.stringify({ lead: r.lead_id ?? null, student: r.student_id ?? null, phone: r.phone ?? null })} />
                    </label>
                    <div className="min-w-0 flex-1">
                      <PersonLink studentId={r.student_id} leadId={r.lead_id} className="font-medium">{r.name}</PersonLink>
                      {r.is_test && <span className="ml-2"><Badge tone="warning">Test</Badge></span>}
                      <div className="truncate text-xs text-muted">
                        {[r.parent_name && `Parent: ${r.parent_name}`, r.phone, r.grade && `Class ${r.grade}${r.section ? ` ${r.section}` : ""}`, r.school].filter(Boolean).join(" · ")}
                      </div>
                      {(r.status || r.next_date || r.siblings) && (
                        <div className="mt-0.5 text-xs">
                          {[r.status && `Status: ${r.status}`, r.next_date && `Next: ${r.next_step ? `${r.next_step}, ` : ""}${r.next_date}`].filter(Boolean).join(" · ")}
                          {r.siblings && <span className="ml-1 rounded bg-surface-2 px-1.5 py-0.5 text-[11px] text-muted">Sibling of {r.siblings}</span>}
                        </div>
                      )}
                      <div className="text-xs text-subtle">
                        {[r.lead_at && `Lead ${date(r.lead_at)}`, r.signed_up_at && `Signed in ${date(r.signed_up_at)}`,
                          r.seconds_watched > 0 && `Watched ${mins(r.seconds_watched)} (last ${date(r.last_watch_at)})`,
                          r.bought_at && `${r.paid_waiting ? "Paid" : "Bought"} ${date(r.bought_at)}`].filter(Boolean).join(" · ")}
                        {r.paid_waiting && <span className="ml-1 font-semibold text-warning">· not signed in yet</span>}
                        {!r.student_id && r.outcome === "won" && !r.paid_waiting && <span className="ml-1 font-semibold text-warning">· not linked to an account</span>}
                      </div>
                    </div>
                    <div className="flex flex-col items-end gap-1">
                      <Badge tone={STAGES[r.stage - 1].tone}>{STAGES[r.stage - 1].label}</Badge>
                      {isBought(r) ? <Badge tone="success">Won</Badge> : isClosed(r) && <Badge tone={OUTCOMES.find((o) => o.id === r.outcome)?.tone}>{OUTCOMES.find((o) => o.id === r.outcome)?.label}</Badge>}
                      {r.stalled && <Badge tone="danger">Stopped</Badge>}
                      {r.source && <span className="text-[11px] text-subtle">from {r.source}</span>}
                      <NotesButton person={r} notes={notesFor(r)} />
                      <TestAccountButton studentId={r.student_id} isTest={r.is_test} name={r.name} />
                      {!r.student_id && r.outcome === "won" && !r.paid_waiting && <LinkLeadButton leadId={r.lead_id} name={r.name} accounts={unlinkedAccounts} />}
                      <DeleteLeadButton leadId={r.lead_id} name={r.name} />
                    </div>
                  </li>
                ))}
                    </ul>
                  </details>
                ))}
              </details>
            ))}
          </div>
        )}
      </Card>}
      {conv && <p className="mt-2 text-xs text-muted">Conversions count everyone (open, closed and bought, test accounts left out). Bought = has the course or marked bought by hand.</p>}
      {rows.length > 500 && <p className="mt-2 text-xs text-muted">Showing the newest 500. Export CSV for everyone.</p>}
      {!conv && <BulkBar schools={schoolList ?? []} />}
      <div className="h-20" aria-hidden="true" />
    </Shell>
  );
}

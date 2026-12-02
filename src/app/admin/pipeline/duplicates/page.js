import Link from "next/link";
import { ArrowLeft, Users } from "lucide-react";
import Shell from "@/components/shell/Shell";
import { Badge, Card, Empty, PageTitle } from "@/components/ui";
import { COURSE_ID } from "@/lib/catalog";
import { requireAdmin } from "@/lib/supabase/server";
import PersonLink from "../../PersonLink";
import { DedupeButton, DeleteLeadButton, MergeIntoButton, NameDuplicateButtons } from "../LeadActions";

export const metadata = { title: "Duplicates · Studio · Beyond Tatva" };

const date = (t) => new Date(t).toLocaleString("en-IN", { day: "numeric", month: "short", year: "numeric", hour: "numeric", minute: "2-digit", timeZone: "Asia/Kolkata" });

export default async function DuplicatesPage() {
  const { supabase } = await requireAdmin();
  const { data, error } = await supabase.rpc("admin_duplicates", { p_course: COURSE_ID });
  // Same name, different phone: held out of the Leads Tracker until someone decides (not until the migration is applied).
  const { data: held } = await supabase.rpc("admin_name_duplicates", { p_course: COURSE_ID });
  const who = (l) => [l.student_name, l.grade && `Class ${l.grade}`, l.school_name || "no school", l.parent_name, l.phone, l.source && `from ${l.source}`, date(l.created_at)].filter(Boolean).join(" · ");
  const groups = new Map();
  for (const r of data ?? []) {
    const key = `${r.match}:${r.match_key}`;
    groups.set(key, [...(groups.get(key) ?? []), r]);
  }
  const leadCopies = [...groups.values()].filter((g) => g[0].match === "phone").reduce((n, g) => n + Math.max(0, g.filter((r) => r.kind === "lead").length - 1), 0);

  return (
    <Shell roles={["admin"]}>
      <PageTitle title="Duplicates" subtitle="People who appear more than once: same phone number (last 10 digits) or same email. Gmail addresses match even with dots or +tags.">
        <Link href="/admin/pipeline" className="btn-secondary"><ArrowLeft size={16} /> Pipeline</Link>
      </PageTitle>
      {error && <p role="alert" className="mb-4 rounded-xl bg-danger-soft p-3 text-sm text-danger">Couldn&apos;t check duplicates: {error.message}</p>}

      {Array.isArray(held) && held.length > 0 && (
        <Card className="mb-4" title={`Same name, different phone (${held.length})`}>
          <p className="mb-3 text-xs text-muted">A new lead (usually a payment on /pay) has the same student name as an older lead but another phone number. It stays out of the Leads Tracker until you decide. Check school, class and parent: two children can share a name.</p>
          <ul className="space-y-4">
            {held.map(({ lead, candidates }) => (
              <li key={lead.id} className="rounded-xl border border-border p-3 text-sm">
                <div className="font-medium">New: <PersonLink leadId={lead.id}>{lead.student_name || lead.phone}</PersonLink></div>
                <div className="mb-2 text-xs text-muted">{who(lead)}</div>
                {candidates.map((c) => (
                  <div key={c.id} className="mb-2 text-xs"><span className="font-medium">Maybe:</span> <PersonLink leadId={c.id}>{c.student_name}</PersonLink> <span className="text-muted">· {who(c)}</span></div>
                ))}
                <NameDuplicateButtons leadId={lead.id} candidates={candidates.map((c) => ({ id: c.id, label: [c.student_name, c.parent_name, c.phone].filter(Boolean).join(", ") }))} />
              </li>
            ))}
          </ul>
        </Card>
      )}

      <div className="mb-4 flex flex-wrap items-start gap-3">
        <DedupeButton count={leadCopies} />
        <p className="max-w-md text-xs text-muted">Keeps the oldest lead for each phone and moves {leadCopies} extra lead cop{leadCopies === 1 ? "y" : "ies"} to the trash. To combine details and notes instead, use “Keep this, merge others” on a lead. Student accounts are never deleted here; use People for that.</p>
      </div>

      {groups.size === 0 ? (
        <Card><Empty icon={Users} title="No duplicates" body="Nobody shares a phone number or email right now." /></Card>
      ) : (
        <div className="space-y-4">
          {[...groups.entries()].map(([key, rows]) => (
            <Card key={key} pad={false} title={`${rows[0].match === "phone" ? "Phone" : "Email"}: ${rows[0].match_key} (${rows.length})`}>
              <ul className="divide-y divide-border border-t border-border">
                {rows.map((r) => (
                  <li key={`${r.kind}-${r.id}`} className="flex flex-wrap items-start gap-3 px-5 py-3 text-sm">
                    <div className="min-w-0 flex-1">
                      <PersonLink studentId={r.kind === "lead" ? null : r.id} leadId={r.kind === "lead" ? r.id : null} className="font-medium">{r.name || r.phone || r.email || "No name"}</PersonLink>
                      <div className="truncate text-xs text-muted">{[r.phone, r.email, r.source && `from ${r.source}`, date(r.created_at)].filter(Boolean).join(" · ")}</div>
                    </div>
                    <div className="flex flex-col items-end gap-1">
                      <Badge tone={r.kind === "lead" ? "neutral" : "primary"}>{r.kind === "lead" ? "Website lead" : "Student account"}</Badge>
                      {r.kind === "lead" && <MergeIntoButton keepId={r.id} name={r.name || r.phone} mergeIds={rows.filter((x) => x.kind === "lead" && x.id !== r.id).map((x) => x.id)} />}
                      {r.kind === "lead" && <DeleteLeadButton leadId={r.id} name={r.name || r.phone} />}
                    </div>
                  </li>
                ))}
              </ul>
            </Card>
          ))}
        </div>
      )}
    </Shell>
  );
}

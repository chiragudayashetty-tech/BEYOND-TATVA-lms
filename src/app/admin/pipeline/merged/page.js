import Link from "next/link";
import { ArrowLeft, Merge } from "lucide-react";
import Shell from "@/components/shell/Shell";
import { Card, Empty, PageTitle } from "@/components/ui";
import { requireAdmin } from "@/lib/supabase/server";
import { NotSiblingsButton, RestoreLeadButton, UnmergeAccountButton } from "../LeadActions";

export const metadata = { title: "Merged & siblings · Pipeline · Studio · Beyond Tatva" };

const date = (t) => (t ? new Date(t).toLocaleString("en-IN", { day: "numeric", month: "short", hour: "numeric", minute: "2-digit", timeZone: "Asia/Kolkata" }) : "");

// Every merge can be undone here: merged accounts (profiles.duplicate_of), merged leads (in the trash for
// 30 days, reason "merged into …") and parent numbers marked as siblings.
export default async function MergedPage() {
  const { supabase } = await requireAdmin();
  const [{ data: dups, error }, { data: trash }, { data: sibs }] = await Promise.all([
    supabase.from("profiles").select("id, full_name, grade, duplicate_of, created_at").not("duplicate_of", "is", null).order("created_at", { ascending: false }).limit(300),
    supabase.rpc("admin_lead_trash"),
    supabase.from("sibling_phones").select("phone_key, marked_at").order("marked_at", { ascending: false }),
  ]);
  const mainIds = [...new Set((dups ?? []).map((d) => d.duplicate_of))];
  const { data: mains } = mainIds.length ? await supabase.from("profiles").select("id, full_name").in("id", mainIds) : { data: [] };
  const mainName = new Map((mains ?? []).map((m) => [m.id, m.full_name]));
  const mergedLeads = (trash ?? []).filter((t) => String(t.reason).startsWith("merged into"));

  return (
    <Shell roles={["admin"]}>
      <PageTitle title="Merged & siblings" subtitle="Undo any merge. Select rows in the Pipeline to merge, mark siblings or delete.">
        <Link href="/admin/pipeline" className="btn-secondary"><ArrowLeft size={16} /> Pipeline</Link>
      </PageTitle>
      {error && <p role="alert" className="mb-4 rounded-xl bg-danger-soft p-3 text-sm text-danger">Couldn&apos;t load merges: {error.message}</p>}

      <Card pad={false} className="mb-4" title={`Merged accounts (${dups?.length ?? 0})`}>
        {!dups?.length ? <div className="p-5"><Empty icon={Merge} title="No merged accounts" body="Accounts you merge in the Pipeline show here." /></div> : (
          <ul className="divide-y divide-border border-t border-border">
            {dups.map((d) => (
              <li key={d.id} className="flex flex-wrap items-center gap-3 px-5 py-3 text-sm">
                <div className="min-w-0 flex-1">
                  <div className="font-medium">{d.full_name || "No name"}{d.grade ? ` · Class ${d.grade}` : ""}</div>
                  <div className="text-xs text-muted">Merged into {mainName.get(d.duplicate_of) || "another account"}</div>
                </div>
                <div className="flex flex-col items-end gap-1"><UnmergeAccountButton id={d.id} name={d.full_name || "this account"} /></div>
              </li>
            ))}
          </ul>
        )}
      </Card>

      <Card pad={false} className="mb-4" title={`Merged leads (${mergedLeads.length})`}>
        {!mergedLeads.length ? <div className="p-5"><Empty icon={Merge} title="No merged leads" body="Merged leads can be restored here for 30 days." /></div> : (
          <ul className="divide-y divide-border border-t border-border">
            {mergedLeads.map((r) => (
              <li key={r.id} className="flex flex-wrap items-center gap-3 px-5 py-3 text-sm">
                <div className="min-w-0 flex-1">
                  <div className="font-medium">{r.name || r.phone}</div>
                  <div className="text-xs text-muted">{[r.phone, r.school, `${r.reason[0].toUpperCase()}${r.reason.slice(1)}`, date(r.deleted_at)].filter(Boolean).join(" · ")}</div>
                </div>
                <div className="flex flex-col items-end gap-1"><RestoreLeadButton id={r.id} /></div>
              </li>
            ))}
          </ul>
        )}
      </Card>

      <Card pad={false} title={`Sibling numbers (${sibs?.length ?? 0})`}>
        {!sibs?.length ? <div className="p-5"><Empty icon={Merge} title="No sibling numbers" body="Numbers you mark as siblings show here." /></div> : (
          <ul className="divide-y divide-border border-t border-border">
            {sibs.map((s) => (
              <li key={s.phone_key} className="flex flex-wrap items-center gap-3 px-5 py-3 text-sm">
                <div className="min-w-0 flex-1"><div className="font-medium">+91 {s.phone_key}</div><div className="text-xs text-muted">Marked {date(s.marked_at)}</div></div>
                <div className="flex flex-col items-end gap-1"><NotSiblingsButton phone={s.phone_key} /></div>
              </li>
            ))}
          </ul>
        )}
      </Card>
    </Shell>
  );
}

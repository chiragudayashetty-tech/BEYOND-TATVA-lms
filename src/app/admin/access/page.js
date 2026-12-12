import { KeyRound } from "lucide-react";
import PersonLink from "../PersonLink";
import Shell from "@/components/shell/Shell";
import { Badge, Card, Empty, SectionDot, PageTitle } from "@/components/ui";
import { COURSE_ID } from "@/lib/catalog";
import { adminPage, isPreview } from "@/lib/supabase/server";
import { fetchAll } from "@/lib/fetch-all";
import KeyGenerator from "../KeyGenerator";
import RosterUpload from "./RosterUpload";

export const metadata = { title: "Access keys · Admin · Beyond Tatva" };

export default async function AccessPage() {
  // Every key (not only the newest 500, so each batch's "used / total" is right), each with the name of
  // who used it in the same request.
  const { keys, schools } = await adminPage(async (supabase) => {
    const [{ data: keys }, { data: schools }] = await Promise.all([
      fetchAll((a, b) => supabase.from("access_keys").select("code, label, created_at, redeemed_at, redeemed_by, redeemer:profiles!access_keys_redeemed_by_fkey(full_name)").order("created_at", { ascending: false }).order("code").range(a, b)),
      supabase.rpc("admin_schools"),
    ]);
    return { keys, schools };
  });
  const names = Object.fromEntries((keys ?? []).filter((k) => k.redeemed_by).map((k) => [k.redeemed_by, k.redeemer?.full_name]));

  const batches = Object.entries(
    (keys ?? []).reduce((acc, k) => ((acc[k.label ?? "No batch name"] ??= []).push(k), acc), {}),
  );

  return (
    <Shell roles={["admin"]}>
      <PageTitle title="School keys" subtitle="For school deals: one key per student. A student signs in, opens Unlock and enters the key to open every paid module. Each key works once." />
      <div className="grid gap-6 xl:grid-cols-[1fr_1.2fr]">
        <Card title={<><SectionDot tone="people" />Create keys</>}>
          <KeyGenerator courseId={COURSE_ID} preview={isPreview} />
          <RosterUpload schools={schools ?? []} courseId={COURSE_ID} preview={isPreview} />
        </Card>

        <div className="space-y-4">
          {batches.length === 0 ? (
            <Empty tone="people" icon={KeyRound} title="No keys yet" body="Create a batch for a school's class, then download the CSV and share one key with each student." />
          ) : batches.map(([label, list]) => {
            const used = list.filter((k) => k.redeemed_by).length;
            return (
              <Card key={label} title={<><SectionDot tone="people" />{label}</>} action={<Badge tone={used === list.length ? "success" : "people"}>{used} / {list.length} used</Badge>} pad={false}>
                <div className="max-h-80 overflow-y-auto">
                  <table className="w-full text-sm">
                    <tbody>
                      {list.map((k) => (
                        <tr key={k.code} className="border-t border-border">
                          <td className="px-5 py-2.5 font-mono">{k.code}</td>
                          <td className="px-5 py-2.5 text-right">
                            {k.redeemed_by
                              ? <span className="text-muted"><PersonLink studentId={k.redeemed_by}>{names[k.redeemed_by] ?? "Student"}</PersonLink> · {new Date(k.redeemed_at).toLocaleDateString("en-IN", { day: "numeric", month: "short" })}</span>
                              : <Badge>Unused</Badge>}
                          </td>
                        </tr>
                      ))}
                    </tbody>
                  </table>
                </div>
              </Card>
            );
          })}
        </div>
      </div>
    </Shell>
  );
}

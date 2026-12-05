"use client";

import { useState, useTransition } from "react";
import { useRouter } from "next/navigation";
import { createClient } from "@/lib/supabase/client";

export default function V3TemplatePairControls({ template }) {
  const [group, setGroup] = useState(template.group_key || "");
  const [englishOk, setEnglishOk] = useState(Boolean(template.parent_english_ok));
  const [notice, setNotice] = useState("");
  const [pending, start] = useTransition();
  const router = useRouter();

  function save(event) {
    event.preventDefault();
    if (group && !/^[a-z0-9_]{1,40}$/.test(group)) return setNotice("Use 1–40 lowercase letters, numbers or underscores for the pair name.");
    start(async () => {
      setNotice("");
      const { error } = await createClient().rpc("admin_wa_template_pair", {
        p_key: template.key,
        p_group: group,
        p_parent_english_ok: englishOk,
      });
      setNotice(error?.message || "Template pairing saved.");
      if (!error) router.refresh();
    });
  }

  return <form className="mt-4 space-y-3 rounded-xl border border-border p-3" onSubmit={save}>
    <p className="text-sm font-medium">English and Kannada pair</p>
    <p className="text-xs text-muted">Give both language versions the same pair name, for example welcome_1. Leave blank to send only this language.</p>
    <label className="label">Pair name<input className="input" value={group} onChange={(event) => setGroup(event.target.value.toLowerCase())} maxLength={40} pattern="[a-z0-9_]{1,40}" placeholder="welcome_1" /></label>
    <label className="flex min-h-11 items-center gap-2 text-sm"><input type="checkbox" checked={englishOk} onChange={(event) => setEnglishOk(event.target.checked)} />May send this message in English to a parent with no student phone</label>
    <div className="flex flex-wrap items-center gap-3"><button className="btn-secondary min-h-11" disabled={pending}>{pending ? "Saving…" : "Save language pair"}</button><span role="status" className="text-sm">{notice}</span></div>
  </form>;
}

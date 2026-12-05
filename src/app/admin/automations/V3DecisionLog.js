"use client";

import { useState, useTransition } from "react";
import { createClient } from "@/lib/supabase/client";

const OUTCOME_LABELS = { queued: "Queued", sent: "Sent", skipped: "Skipped", delayed: "Delayed", cancelled: "Cancelled", failed: "Failed" };
const dateTime = (value) => new Date(value).toLocaleString("en-IN", { timeZone: "Asia/Kolkata", dateStyle: "medium", timeStyle: "short" });

export default function V3DecisionLog({ rule = null, student = null, lead = null }) {
  const [rows, setRows] = useState([]);
  const [notice, setNotice] = useState("");
  const [loaded, setLoaded] = useState(false);
  const [pending, startTransition] = useTransition();

  function load(before = null, reset = false) {
    startTransition(async () => {
      setNotice("");
      try {
        const { data, error } = await createClient().rpc("wa_v3_decisions", {
          p_rule: rule,
          p_student: student,
          p_lead: lead,
          p_limit: 100,
          p_before: before,
        });
        if (error) { setNotice(error.message); return; }
        const result = data || [];
        setRows((current) => reset ? result : [...current, ...result]);
        setLoaded(true);
      } catch (error) {
        setNotice(error?.message || "Could not load WhatsApp history. Please try again.");
      }
    });
  }

  return <details className="mt-3 rounded-xl border border-border px-3">
    <summary className="flex min-h-11 cursor-pointer items-center font-medium" onClick={() => { if (!loaded && !pending) load(null, true); }}>
      {rule ? "Why this rule sent or skipped messages" : "WhatsApp automation why-log"}
    </summary>
    <div className="space-y-3 pb-3">
      {rows.length === 0 && loaded && <p className="text-sm text-muted">No WhatsApp automation decisions yet.</p>}
      {rows.map((row) => <article key={row.id} className="rounded-lg bg-surface-2 p-3 text-sm">
        <div className="flex flex-wrap items-center gap-x-2 gap-y-1">
          <span className="font-semibold">{OUTCOME_LABELS[row.outcome] || row.outcome}</span>
          {row.rule && <span>{row.rule}</span>}
          {row.name && <span>· {row.name}</span>}
          {row.phone && <span className="text-muted">· {row.phone}</span>}
          <time className="text-xs text-muted">{dateTime(row.at)}</time>
        </div>
        {row.reason && <p className="mt-1 text-muted">{row.reason}</p>}
      </article>)}
      {notice && <p role="alert" className="text-sm text-danger">{notice}</p>}
      {pending && <p role="status" className="text-sm text-muted">Loading…</p>}
      {loaded && rows.length >= 100 && <button type="button" className="btn-secondary min-h-11" disabled={pending} onClick={() => load(rows.at(-1)?.id)}>Load older decisions</button>}
      {loaded && <button type="button" className="min-h-11 text-sm text-primary underline" disabled={pending} onClick={() => load(null, true)}>Refresh</button>}
    </div>
  </details>;
}

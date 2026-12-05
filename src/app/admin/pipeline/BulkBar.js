"use client";

import { useEffect, useState, useTransition } from "react";
import { useRouter } from "next/navigation";
import { Merge, Trash2, Users, X } from "lucide-react";
import { bulkDelete, bulkMerge, bulkSiblings } from "@/app/admin/actions";

// Pipeline rows carry <input class="bulk-sel" data-item='{"lead","student","phone"}'>; this bar acts on the ticked ones.
const ticked = () => [...document.querySelectorAll("input.bulk-sel:checked")];
const items = () => ticked().map((el) => { try { return JSON.parse(el.dataset.item); } catch { return null; } }).filter(Boolean);

export default function BulkBar() {
  const [count, setCount] = useState(0);
  const [msg, setMsg] = useState(null);
  const [pending, start] = useTransition();
  const router = useRouter();

  useEffect(() => {
    const on = (e) => { if (e.target?.classList?.contains("bulk-sel")) setCount(ticked().length); };
    document.addEventListener("change", on);
    return () => document.removeEventListener("change", on);
  }, []);

  const clear = () => { ticked().forEach((el) => { el.checked = false; }); setCount(0); };
  const go = (fn) => start(async () => {
    const res = await fn();
    setMsg({ ok: res.ok, text: res.ok ? res.message : res.error });
    if (res.ok) { clear(); router.refresh(); }
  });

  function del() {
    const list = items();
    const accounts = new Set(list.map((i) => i.student).filter(Boolean)).size;
    const leads = new Set(list.map((i) => i.lead).filter(Boolean)).size;
    if (!accounts) {
      if (confirm(`Move ${leads} lead${leads === 1 ? "" : "s"} to the trash? You can restore them for 30 days.`)) go(() => bulkDelete(list));
      return;
    }
    const typed = prompt(`${leads ? `${leads} lead${leads === 1 ? "" : "s"} go to the trash (restorable).\n` : ""}${accounts} student account${accounts === 1 ? "" : "s"} will be DELETED FOR GOOD: progress, quiz answers and uploads. Payments stay in Reconciliation.\n\nType DELETE ${accounts} to confirm.`);
    if (typed !== null) go(() => bulkDelete(list, typed));
  }

  if (!count && !msg) return null;
  return (
    <div className="fixed inset-x-0 bottom-0 z-40 border-t border-border bg-surface/95 px-4 py-3 shadow-2xl backdrop-blur">
      <div className="mx-auto flex max-w-5xl flex-wrap items-center gap-2">
        {count > 0 && <>
          <span className="mr-1 text-sm font-semibold">{count} selected</span>
          <button type="button" disabled={pending || count < 2} className="btn-secondary min-h-11"
            onClick={() => { if (confirm("Same child in these rows? They become one (undo under Merged & siblings).")) go(() => bulkMerge(items())); }}>
            <Merge size={16} /> Merge (same child)
          </button>
          <button type="button" disabled={pending || count < 2} className="btn-secondary min-h-11" onClick={() => go(() => bulkSiblings(items(), true))}>
            <Users size={16} /> Siblings
          </button>
          <button type="button" disabled={pending} className="btn-secondary min-h-11 text-danger" onClick={del}>
            <Trash2 size={16} /> Delete
          </button>
          <button type="button" disabled={pending} className="min-h-11 px-2 text-sm text-muted" onClick={clear}><X size={16} className="inline" /> Clear</button>
        </>}
        {pending && <span className="text-sm text-muted">Working…</span>}
        {msg && !pending && <span role="status" className={`text-sm ${msg.ok ? "text-success" : "text-danger"}`}>{msg.text} <button type="button" className="ml-1 underline" onClick={() => setMsg(null)}>OK</button></span>}
      </div>
    </div>
  );
}

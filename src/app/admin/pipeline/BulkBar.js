"use client";

import { useEffect, useState, useTransition } from "react";
import { useRouter } from "next/navigation";
import { CheckSquare, Merge, Pencil, Trash2, Users, X } from "lucide-react";
import { bulkDelete, bulkEdit, bulkMerge, bulkSiblings } from "@/app/admin/actions";

// Pipeline rows carry <input class="bulk-sel" data-item='{"lead","student","phone"}'>; this bar acts on the ticked ones.
const ticked = () => [...document.querySelectorAll("input.bulk-sel:checked")];
const items = () => ticked().map((el) => { try { return JSON.parse(el.dataset.item); } catch { return null; } }).filter(Boolean);

export default function BulkBar({ schools = [] }) {
  const [count, setCount] = useState(0);
  const [edit, setEdit] = useState(false);
  const [msg, setMsg] = useState(null);
  const [pending, start] = useTransition();
  const router = useRouter();

  useEffect(() => {
    const on = (e) => { if (e.target?.classList?.contains("bulk-sel")) setCount(ticked().length); };
    document.addEventListener("change", on);
    return () => document.removeEventListener("change", on);
  }, []);

  const clear = () => { ticked().forEach((el) => { el.checked = false; }); setCount(0); setEdit(false); };
  // Tick every row on the page (or untick them all).
  const all = () => {
    const boxes = [...document.querySelectorAll("input.bulk-sel")];
    const on = boxes.some((el) => !el.checked);
    boxes.forEach((el) => { el.checked = on; });
    setCount(on ? boxes.length : 0);
  };
  const move = (outcome, label) => {
    if (confirm(`Move ${count} selected to ${label}?${outcome === "won" ? " This is a sales label only; it doesn't unlock the course." : ""}`)) go(() => bulkEdit(items(), { outcome }));
  };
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

  if (!count && !msg) {
    return <button type="button" onClick={all} className="fixed bottom-4 right-4 z-30 btn-secondary min-h-11 shadow-lg"><CheckSquare size={16} /> Select all</button>;
  }
  return (
    <div className="fixed inset-x-0 bottom-0 z-40 border-t border-border bg-surface/95 px-4 py-3 shadow-2xl backdrop-blur">
      <div className="mx-auto flex max-w-5xl flex-wrap items-center gap-2">
        {count > 0 && <>
          <span className="mr-1 text-sm font-semibold">{count} selected</span>
          <button type="button" className="btn-ghost min-h-11 px-2 text-sm" onClick={all}>All on page</button>
          <select aria-label="Move selected to" disabled={pending} className="input min-h-11 w-auto" value=""
            onChange={(e) => { const [o, l] = e.target.value.split("|"); if (o) move(o, l); }}>
            <option value="">Move to…</option>
            <option value="open|Open">Open</option>
            <option value="lost|Closed">Closed</option>
            <option value="won|Bought / enrolled">Bought / enrolled (label)</option>
            <option value="dnc|Do not contact">Do not contact</option>
          </select>
          <button type="button" disabled={pending} className={`${edit ? "btn-primary" : "btn-secondary"} min-h-11`} onClick={() => setEdit(!edit)}>
            <Pencil size={16} /> Edit
          </button>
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
        {edit && count > 0 && <EditPanel schools={schools} pending={pending} onSave={(changes) => go(() => bulkEdit(items(), changes))} />}
        {msg && !pending && <span role="status" className={`text-sm ${msg.ok ? "text-success" : "text-danger"}`}>{msg.text} <button type="button" className="ml-1 underline" onClick={() => setMsg(null)}>OK</button></span>}
      </div>
    </div>
  );
}

// Only filled-in fields change; "Clear" options empty a field on purpose.
function EditPanel({ schools, pending, onSave }) {
  const [school, setSchool] = useState("");
  function submit(e) {
    e.preventDefault();
    const fd = new FormData(e.currentTarget);
    const v = (k) => String(fd.get(k) ?? "").trim();
    const c = {};
    if (v("status")) c.status = v("status") === "-" ? "" : v("status");
    if (school === "other" && v("school_name")) c.school_name = v("school_name");
    else if (school === "none") c.school_name = "";
    else if (school) c.school_id = school;
    if (school) c.move_account = fd.get("move") === "on";
    if (v("grade")) c.grade = v("grade") === "-" ? "" : Number(v("grade"));
    if (v("section")) c.section = v("section") === "-" ? "" : v("section");
    if (v("next_step")) c.next_step = v("next_step") === "-" ? "" : v("next_step");
    if (fd.get("clear_date") === "on") c.next_date = ""; else if (v("next_date")) c.next_date = v("next_date");
    onSave(c);
  }
  return (
    <form onSubmit={submit} className="mt-2 grid w-full grid-cols-2 gap-2 sm:grid-cols-4">
      <label><span className="label">Status text</span><input name="status" maxLength={80} className="input" placeholder="unchanged (- clears)" /></label>
      <label className="col-span-2 sm:col-span-1"><span className="label">School</span>
        <select value={school} onChange={(e) => setSchool(e.target.value)} className="input">
          <option value="">unchanged</option>{schools.map((s) => <option key={s.id} value={s.id}>{s.name}</option>)}
          <option value="other">Other (type)</option><option value="none">No school</option>
        </select></label>
      {school === "other" && <label><span className="label">School name</span><input name="school_name" required maxLength={120} className="input" /></label>}
      <label><span className="label">Class</span><select name="grade" className="input" defaultValue="">
        <option value="">unchanged</option>{Array.from({ length: 12 }, (_, i) => i + 1).map((g) => <option key={g} value={g}>{g}</option>)}<option value="-">Clear</option></select></label>
      <label><span className="label">Section</span><input name="section" maxLength={10} className="input" placeholder="unchanged (- clears)" /></label>
      <label className="col-span-2"><span className="label">Next step</span><input name="next_step" maxLength={200} className="input" placeholder="unchanged (- clears)" /></label>
      <label><span className="label">Next date</span><input name="next_date" type="date" className="input" /></label>
      <label className="flex min-h-11 items-center gap-2 text-sm"><input type="checkbox" name="clear_date" className="h-5 w-5" /> Clear next date</label>
      {school && <label className="col-span-2 flex min-h-11 items-center gap-2 text-sm sm:col-span-4"><input type="checkbox" name="move" defaultChecked className="h-5 w-5" /> Also move their student accounts (they leave classes at the old school)</label>}
      <div className="col-span-2 sm:col-span-4"><button disabled={pending} className="btn-primary min-h-11">Save for selected</button></div>
    </form>
  );
}

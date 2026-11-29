"use client";

import { useState } from "react";
import { createClient } from "@/lib/supabase/client";
import bodies from "./starter-previews.json";
import { blankLabel } from "@/lib/wa-blanks";

export default function TemplatePreview({ message }) {
  const [values, setValues] = useState({});
  const [busy,setBusy] = useState(false);
  const [status,setStatus] = useState("");
  const copy = message.body || bodies[message.campaign] || bodies[message.key];
  if (!copy) return null;
  const [body, inlineButtons] = copy.split(/\nButtons: ?/);
  const buttons = message.buttons_preview || inlineButtons;
  const fields = [...new Set(Array.from(body.matchAll(/\{\{(\d+)\}\}/g), match => Number(match[1])))].sort((a,b) => a-b);
  const label = n => message.params?.[n-1] ? blankLabel(message.params[n-1]) : `Detail ${n}`;
  return <details className="mt-3 rounded-xl border border-border p-3">
    <summary className="cursor-pointer py-2 font-semibold">Preview message</summary>
    <p className="my-2 text-sm text-muted">Enter sample details to see what the message will say.</p>
    <div className="grid gap-2 sm:grid-cols-2">{fields.map(n => <label key={n} className="label">{label(n)}
      <input className="input" maxLength={60} value={values[n] || ""} onChange={e => setValues({...values, [n]:e.target.value})}/>
    </label>)}</div>
    <p className="mt-3 whitespace-pre-wrap rounded-xl bg-surface-2 p-4">{body.replace(/\{\{(\d+)\}\}/g, (_, n) => values[n]?.trim() || `[${label(n)}]`)}</p>
    <button type="button" className="btn-secondary my-2" disabled={busy || fields.some(n=>!values[n]?.trim())} onClick={async()=>{setBusy(true);try{const {error}=await createClient().rpc("wa_queue_test",{p_template:message.key,p_params:fields.map(n=>values[n].trim())});setStatus(error?.message || "Test queued for your saved test number.");}catch{setStatus("Could not queue the test. Try again.");}finally{setBusy(false);}}}>Send test to me</button><p role="status">{status}</p>
    {buttons && <ul className="mt-2 space-y-1 break-words text-sm text-muted">{buttons.split(" | ").map(button => <li key={button}>{button}</li>)}</ul>}
  </details>;
}

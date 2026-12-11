"use client";

import { useState, useTransition } from "react";
import { useRouter } from "next/navigation";
import { Card, Badge } from "@/components/ui";
import { saveTemplate, deleteTemplate } from "./actions";
import { MediaPicker } from "./AutomationControls";
import TemplatePreview from "./TemplatePreview";
import V3TemplatePairControls from "./V3TemplatePairControls";
import { splitModule } from "@/lib/wa-blanks";

export default function Templates({ messages, catalog, catalogReady, v3Ready, modules = [] }) {
  const [editing, setEditing] = useState(null);
  const [deleteNote, setDeleteNote] = useState("");
  const [deleting, startDelete] = useTransition();
  const router = useRouter();
  const remove = (message) => {
    if (!window.confirm(`Delete "${message.title}"? This can't be undone. Past send history is kept.`)) return;
    startDelete(async () => {
      const result = await deleteTemplate(message.key);
      setDeleteNote(result.ok ? "" : result.error || "Could not delete. Please try again.");
      if (result.ok) router.refresh();
    });
  };
  const [version, setVersion] = useState(0);
  const open = (value) => { setEditing(value); setVersion(v => v + 1); };
  return <div className="space-y-4">
    <Card title="Your templates" action={<button className="btn-primary" onClick={() => open({})}>Create template</button>}>
      <p className="text-sm text-muted">Create your own messages here. Approve the matching text and campaign in AiSensy before sending.</p>
      {!messages.length && <p className="mt-4 text-sm">No templates yet. Create your first message to get started.</p>}
    </Card>
    {editing && <TemplateEditor key={version} initial={editing} catalog={catalog} catalogReady={catalogReady} modules={modules} close={() => setEditing(null)} />}
    {messages.map(message => <Card key={message.key} title={message.title} action={<Badge>{message.active ? "Ready" : "Off"}</Badge>}>
      <p className="break-words text-sm text-muted">{message.campaign} · {message.language} · <Badge tone={message.category === "marketing" ? "warning" : "neutral"}>{message.category}</Badge></p>
      <TemplatePreview message={message} />
      {v3Ready ? <V3TemplatePairControls template={message} /> : <p className="mt-3 text-sm text-muted">Pairing language versions needs the WhatsApp v3 database update.</p>}
      <div className="mt-3 flex flex-wrap gap-2">
        <button className="btn-secondary" onClick={() => open(message)}>Edit</button>
        <button className="btn-secondary" onClick={() => open({...message, key: undefined, title: `${message.title} copy`, campaign: "", active: false})}>Duplicate</button>
        <button className="btn-secondary" disabled={deleting} onClick={() => remove(message)}>Delete</button>
      </div>
    </Card>)}
    {deleteNote && <p role="alert" className="text-sm">{deleteNote}</p>}
  </div>;
}

function TemplateEditor({ initial, catalog, catalogReady, modules, close }) {
  const [draft, setDraft] = useState({ title: "", campaign: "", language: "en", category: "utility", body: "", header_type: "none", media_url: "", params: [], active: false, ...initial });
  const [notice, setNotice] = useState("");
  const [pending, start] = useTransition();
  const router = useRouter();
  const set = (key, value) => setDraft(d => ({...d, [key]: value}));
  const numbers = [...new Set(Array.from(draft.body.matchAll(/\{\{(\d+)\}\}/g), m => Number(m[1])))].sort((a,b) => a-b);
  const validNumbers = numbers.every((n,i) => n === i + 1) && numbers.length <= 10;
  const params = numbers.map(n => draft.params[n-1] ?? "");
  const example = n => catalog.find(f => f.key === splitModule(params[n-1])[0])?.example || params[n-1] || `[Blank ${n}]`;
  const moduleFillers = catalog.filter(f => f.module);
  const generalFillers = catalog.filter(f => !f.module);
  // Which module each blank is about: "" = not a module filler, "current" = the module the message is about, "0".."5".
  const [modes, setModes] = useState(() => Object.fromEntries((initial.params || []).map((p, i) => {
    const [base, mod] = splitModule(p);
    return [i + 1, mod ?? (moduleFillers.some(f => f.key === base) ? "current" : "")];
  })));
  return <Card title={initial.key ? "Edit template" : "Create template"}>
    <form className="space-y-4" onSubmit={e => {
      e.preventDefault();
      if (!validNumbers || params.some(p => !p.trim())) return setNotice("Fill every blank. Number blanks in order from {{1}} to {{10}}.");
      if (draft.header_type !== "none" && !draft.media_url) return setNotice("Upload the matching media file first.");
      start(async () => {
        try {
          const result = await saveTemplate({...draft, key: initial.key || `t_${crypto.randomUUID().replaceAll("-", "")}`, params, media_url: draft.header_type === "none" ? "" : draft.media_url});
          if (!result.ok) return setNotice(result.error);
          router.refresh(); close();
        } catch { setNotice("Could not save. Please try again."); }
      });
    }}>
      <fieldset disabled={pending} className="space-y-4">
        <div className="grid gap-3 sm:grid-cols-2">
          <label className="label">Display name<input className="input" required maxLength={80} value={draft.title} onChange={e => set("title", e.target.value)} /></label>
          <label className="label">AiSensy campaign name (exact)<input className="input" required maxLength={100} value={draft.campaign} onChange={e => set("campaign", e.target.value)} /></label>
          <label className="label">Category<select className="input" value={draft.category} onChange={e => set("category", e.target.value)}><option value="utility">Utility</option><option value="marketing">Marketing</option></select></label>
          <label className="label">Language<select className="input" value={draft.language} onChange={e => set("language", e.target.value)}><option value="en">English</option><option value="kn">Kannada</option></select></label>
        </div>
        <label className="label">Body text<textarea className="input" required rows={5} maxLength={1500} value={draft.body} onChange={e => set("body", e.target.value)} /></label>
        <p className="text-xs text-muted">Use numbered blanks: {"{{1}}, {{2}}, …"}. Match your approved AiSensy text.</p>
        {!validNumbers && <p role="alert">Number blanks in order, starting with {"{{1}}"}. Up to 10 blanks are supported.</p>}
        {!catalogReady && <p className="text-sm text-muted">Automatic fillers are coming soon. Fixed text is available now. Existing mappings are kept when you edit.</p>}
        {numbers.map(n => {
          const value = draft.params[n-1] ?? "";
          const mode = modes[n] ?? "";
          const [base] = splitModule(value);
          const list = mode ? moduleFillers : generalFillers;
          const known = list.some(f => f.key === base);
          const update = v => set("params", Array.from({length: Math.max(...numbers)}, (_,i) => i === n-1 ? v : draft.params[i] ?? ""));
          const withModule = (key, m) => !key ? "" : m === "current" ? key : `${key}@${m}`;
          return <div key={n} className="space-y-2 rounded-xl border border-border p-3">
            <p className="font-medium">{`Blank {{${n}}}`}</p>
            <div className="grid gap-2 sm:grid-cols-2">
              <label className="label">Module<select className="input" value={mode} onChange={e => {
                const m = e.target.value;
                setModes(x => ({...x, [n]: m}));
                update(m && moduleFillers.some(f => f.key === base) ? withModule(base, m) : "");
              }}>
                <option value="">Not about a module</option>
                <option value="current">Module the message is about</option>
                {modules.map(m => <option key={m.position} value={String(m.position)}>{`${m.label ?? `Module ${m.position}`}: ${m.title}`}</option>)}
              </select></label>
              <label className="label">Filler<select className="input" value={known ? base : "__fixed"} onChange={e => update(e.target.value === "__fixed" ? "" : mode ? withModule(e.target.value, mode) : e.target.value)}>
                {mode ? <option value="__fixed" disabled>Pick a filler</option> : <option value="__fixed">Fixed text</option>}
                {list.map(f => <option key={f.key} value={f.key}>{f.label}</option>)}
              </select></label>
            </div>
            {!known && !mode && <label className="label">Text or existing mapping<input className="input" required maxLength={60} value={value} onChange={e => update(e.target.value)} /></label>}
          </div>;
        })}
        <label className="label">Media type<select className="input" value={draft.header_type} onChange={e => { set("header_type", e.target.value); set("media_url", ""); }}><option value="none">None</option><option value="image">Image</option><option value="document">PDF</option><option value="video">Video</option></select></label>
        {draft.header_type === "image" && <label className="flex min-h-11 items-center gap-2 text-sm"><input type="checkbox" checked={draft.media_url === "module:thumbnail"} onChange={e => set("media_url", e.target.checked ? "module:thumbnail" : "")} />Send the module&apos;s thumbnail (changes with the module each week)</label>}
        {draft.header_type === "image" && draft.media_url === "module:thumbnail" && <p className="text-xs text-muted">Each message shows the thumbnail of the module it is about: the event&apos;s module, or the one unlocked this week for the student&apos;s batch. Upload thumbnails in Content.</p>}
        {draft.header_type !== "none" && draft.media_url !== "module:thumbnail" && <MediaPicker value={draft.media_url || ""} onChange={v => set("media_url", v)} />}
        <label className="flex items-center gap-2 text-sm"><input type="checkbox" checked={draft.active} onChange={e => set("active", e.target.checked)} /> Can be sent</label>
        <div className="rounded-xl bg-surface-2 p-4"><h3 className="font-semibold">Live preview</h3><p className="mt-2 whitespace-pre-wrap break-words">{draft.body.replace(/\{\{(\d+)\}\}/g, (_,n) => example(Number(n))) || "Your message preview appears here."}</p><p className="mt-2 text-xs text-muted">Example values only. Save, then open Preview message to send a test.</p></div>
      </fieldset>
      <p role="status" className="text-sm">{notice}</p>
      <div className="flex flex-wrap gap-2"><button className="btn-primary" disabled={pending}>{pending ? "Saving…" : "Save template"}</button><button type="button" className="btn-secondary" disabled={pending} onClick={close}>Cancel</button></div>
    </form>
  </Card>;
}

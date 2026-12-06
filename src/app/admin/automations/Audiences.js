"use client";

import { useEffect, useState, useTransition } from "react";
import { useRouter } from "next/navigation";
import { Card } from "@/components/ui";
import { createClient } from "@/lib/supabase/client";

const optionsFor = field => Array.isArray(field.options) ? field.options.map(o => typeof o === "object" ? { value: String(o.value ?? o.key), label: o.label } : { value: String(o), label: String(o) }) : [];

export default function Audiences({ segments }) {
  const [catalog, setCatalog] = useState(null);
  const [selected, setSelected] = useState(null);
  const [revision, setRevision] = useState(0);
  useEffect(() => {
    let active = true;
    createClient().rpc("wa_filter_catalog").then(({data,error}) => { if(active) setCatalog(!error && Array.isArray(data) ? data : []); }).catch(() => { if(active) setCatalog([]); });
    return () => { active = false; };
  }, []);
  const [counts, setCounts] = useState({});
  const ids = segments.map(s => s.id).join(",");
  useEffect(() => {
    let active = true;
    const db = createClient();
    segments.forEach(s => {
      db.rpc("wa_audience_sample", {p_segment: s.id})
        .then(({data,error}) => { if(active) setCounts(c => ({...c,[s.id]: error || typeof data?.count !== "number" ? "error" : data.count})); })
        .catch(() => { if(active) setCounts(c => ({...c,[s.id]:"error"})); });
    });
    return () => { active = false; };
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [ids, revision]);
  const countLabel = id => counts[id] === undefined ? "Counting…" : counts[id] === "error" ? "Count unavailable" : `${counts[id]} ${counts[id] === 1 ? "number" : "numbers"}`;
  const router = useRouter();
  const [deleting, setDeleting] = useState(null);
  const [listNotice, setListNotice] = useState("");
  const remove = async segment => {
    if (!window.confirm(`Delete the audience "${segment.name}"? This can't be undone.`)) return;
    setDeleting(segment.id); setListNotice("");
    try {
      const {error} = await createClient().from("wa_segments").delete().eq("id", segment.id);
      if (error) setListNotice(error.code === "23503" ? `"${segment.name}" is used by a rule. Delete or change that rule first.` : "Could not delete this audience. Please try again.");
      else { if (selected?.id === segment.id) setSelected(null); router.refresh(); }
    } catch { setListNotice("Could not delete this audience. Please try again."); }
    setDeleting(null);
  };
  const edit = segment => { setSelected(segment); setRevision(r => r+1); };
  return <div className="space-y-4">
    <Card title="Saved audiences" action={<button className="btn-primary" onClick={() => edit({})}>Create audience</button>}>
      <p className="text-sm text-muted">Choose who should receive a message. Every filter you add must match.</p>
      {!segments.length && <p className="mt-3 text-sm">No audiences yet. Start by creating one.</p>}
      <ul className="mt-3 space-y-2">{segments.map(s => <li id={`audience-${s.id}`} key={s.id} className="flex min-w-0 items-center justify-between gap-3"><span className="min-w-0"><span className="block break-words">{s.name}</span><span className="block text-sm text-muted">{countLabel(s.id)}</span></span><span className="flex shrink-0 gap-2"><button className="btn-secondary" onClick={() => edit(s)}>Edit</button><button className="btn-secondary text-red-500" disabled={deleting === s.id} onClick={() => remove(s)}>{deleting === s.id ? "Deleting…" : "Delete"}</button></span></li>)}</ul>
      {listNotice && <p role="alert" className="mt-3 text-sm text-red-500">{listNotice}</p>}
    </Card>
    {catalog === null ? <p role="status">Loading filters…</p> : !catalog.length && <Card title="Audience filters coming soon"><p className="text-sm text-muted">We&apos;re setting up the filter choices. Your saved audiences are kept safe.</p></Card>}
    {selected && <AudienceEditor key={revision} segment={selected} catalog={catalog || []} close={() => setSelected(null)} />}
  </div>;
}

function AudienceEditor({ segment, catalog, close }) {
  const [name, setName] = useState(segment.name || "");
  const [filters, setFilters] = useState(segment.filters || {});
  const [recipient, setRecipient] = useState(segment.recipient || "parent");
  const [notice, setNotice] = useState("");
  const [sample, setSample] = useState(null);
  const [pending, start] = useTransition();
  const router = useRouter();
  const unchanged = JSON.stringify(filters) === JSON.stringify(segment.filters || {}) && recipient === (segment.recipient || "parent");
  const draftKey = JSON.stringify([filters, recipient]);
  useEffect(() => {
    let active = true;
    const timer = setTimeout(async () => {
      try {
        const db = createClient();
        const {data,error} = segment.id && unchanged
          ? await db.rpc("wa_audience_sample", {p_segment: segment.id})
          : await db.rpc("wa_audience_count", {p_filters: JSON.parse(draftKey)[0], p_recipient: JSON.parse(draftKey)[1]});
        if (active) setSample(error ? {error: "Could not count this audience. Check each filter has a value."} : data);
      } catch { if(active) setSample({error: "Could not count this audience. Please try again."}); }
    }, 500);
    return () => { active = false; clearTimeout(timer); };
  }, [segment.id, unchanged, draftKey]);
  const update = (key,value) => { setSample(null); setFilters(f => ({...f,[key]:value})); };
  const unknown = Object.keys(filters).filter(key => !catalog.some(f => f.key === key));
  return <Card title={segment.id ? "Edit audience" : "Create audience"}>
    <form className="space-y-4" onSubmit={e => {
      e.preventDefault();
      start(async () => {
        try {
          const data = {name: name.trim(), recipient, filters};
          const db = createClient();
          const {error} = segment.id ? await db.from("wa_segments").update(data).eq("id",segment.id) : await db.from("wa_segments").insert(data);
          if(error) return setNotice("Could not save this audience. Please try again.");
          router.refresh(); close();
        } catch { setNotice("Could not save this audience. Please try again."); }
      });
    }}>
      <label className="label">Audience name<input className="input" required maxLength={80} value={name} onChange={e=>setName(e.target.value)} /></label>
      <label className="label">Recipient<select className="input" value={recipient} onChange={e=>{setSample(null);setRecipient(e.target.value);}}><option value="parent">Parent</option><option value="student">Student</option><option value="both">Both (parent and student)</option></select></label>
      {!catalog.length && <p className="text-sm text-muted">Filters and saving are coming soon.</p>}
      {catalog.map(field => {
        const enabled = Object.hasOwn(filters,field.key);
        const options = optionsFor(field);
        const supported = ["multi","number","date","enum"].includes(field.type) && (!["multi","enum"].includes(field.type) || options.length > 0);
        return <fieldset key={field.key} className="min-w-0 space-y-2 rounded-xl border border-border p-3">
          <legend className="px-1 text-sm font-semibold">{field.label}</legend>
          <label className="flex min-h-11 items-center gap-2 text-sm"><input type="checkbox" disabled={!supported} checked={enabled} onChange={e => {setSample(null);setFilters(f => { const next={...f}; if(e.target.checked) next[field.key]=field.type==="multi"?[]:"";else delete next[field.key];return next;});}} />Use this filter</label>
          {!supported && <p className="text-sm text-muted">This filter is coming soon.</p>}
          {enabled && supported && (field.type === "multi" ? <div className="space-y-1">{options.map(o => <label key={o.value} className="flex min-h-11 items-center gap-2 text-sm"><input type="checkbox" checked={Array.isArray(filters[field.key]) && filters[field.key].includes(o.value)} onChange={e => update(field.key,e.target.checked ? [...(filters[field.key] || []),o.value] : filters[field.key].filter(v=>v!==o.value))} />{o.label}</label>)}</div> : field.type === "enum" ? <label className="label">Value<select className="input" required value={filters[field.key]} onChange={e=>update(field.key,e.target.value)}><option value="">Choose a value</option>{options.map(o=><option key={o.value} value={o.value}>{o.label}</option>)}</select></label> : <label className="label">Value<input className="input" required type={field.type} min={field.type==="number"?0:undefined} value={filters[field.key]} onChange={e=>update(field.key,field.type==="number" && e.target.value!=="" ? Number(e.target.value):e.target.value)} /></label>)}
        </fieldset>;
      })}
      {unknown.length > 0 && <p className="text-sm text-muted">Existing filters are preserved. Editing older filters is coming soon.</p>}
      <div role="status" className="rounded-xl bg-surface-2 p-3 text-sm">{sample?.error || (sample ? `${sample.count} eligible numbers · ${(sample.sample || []).slice(0,5).join(", ") || "No sample names"}` : "Counting recipients…")}</div>
      <p role="status" className="text-sm">{notice}</p>
      <div className="flex flex-wrap gap-2"><button className="btn-primary" disabled={pending || !catalog.length}>Save audience</button><button type="button" className="btn-secondary" disabled={pending} onClick={close}>Cancel</button></div>
    </form>
  </Card>;
}

"use client";
import { useState, useTransition } from "react";
import { useRouter } from "next/navigation";
import { createClient } from "@/lib/supabase/client";
import { MediaPicker } from "./AutomationControls";

export default function Outreach({ tab, segments, messages, settings, broadcasts, configured }) {
  const router = useRouter();
  const [pending,start] = useTransition();
  const [notice,setNotice] = useState("");
  const [segment,setSegment] = useState("");
  const [preview,setPreview] = useState(null);
  const [template,setTemplate] = useState("");
  const [values,setValues] = useState({});
  const [media,setMedia] = useState("");
  const chosen = messages.find(t=>t.key===template);
  const inputs = (chosen?.params || []).filter(v=>v.startsWith("input:")).map(v=>v.slice(6));
  const [at,setAt] = useState("");
  const run = (operation,success) => start(async () => {
    setNotice("");
    try {
      const result = await operation(createClient());
      if(result.error) throw new Error(result.error.message);
      setNotice(success); router.refresh();
    } catch(error) { setNotice(error.message); }
  });
  const audiencePicker = <label className="label">Audience<select required className="input" value={segment} onChange={e=>{setSegment(e.target.value);setPreview(null);}}>
    <option value="">Choose an audience</option>{segments.map(s=><option key={s.id} value={s.id}>{s.name}</option>)}</select></label>;
  const check = <button type="button" className="btn-secondary" disabled={!segment || pending || (tab==="broadcast" && !template)} onClick={()=>run(async db=>{
    const res=await db.rpc("wa_audience_sample",{p_segment:segment});
    if(res.error)return res;
    let person=null;
    if(tab==="broadcast"){
      const rendered=await db.rpc("wa_preview",{p_segment:segment,p_template:template,p_values:values});
      if(rendered.error)return rendered;
      person=rendered.data;
    }
    setPreview({...res.data,id:segment,person});return res;
  },"Audience checked")}>Check recipients</button>;
  const sample = preview?.id===segment && <p>{preview.count} eligible numbers · {(preview.sample || []).join(", ")}</p>;
  return <div className="card space-y-4 p-5">
    {tab==="broadcast" && <><h2 className="text-xl font-semibold">Schedule a broadcast</h2>
      <label className="label">Message<select className="input" value={template} onChange={e=>{setTemplate(e.target.value);setValues({});setMedia("");setPreview(null);}}><option value="">Choose a template</option>{messages.map(t=><option key={t.key} value={t.key}>{t.title}</option>)}</select></label>
      <p className="whitespace-pre-wrap">{messages.find(t=>t.key===template)?.body}</p>
      {chosen && chosen.header_type!=="none" && <div><p className="label">Header for this broadcast</p><MediaPicker value={media || chosen.media_url || ""} onChange={setMedia}/></div>}
      {inputs.map(name=><label key={name} className="label">{name}<input className="input" value={values[name]||""} maxLength={60} onChange={e=>{setValues({...values,[name]:e.target.value});setPreview(null);}}/></label>)}
      {audiencePicker}{check}{sample}
      {preview?.person && <div className="rounded-xl bg-surface-2 p-4"><p className="font-semibold">Preview for {preview.person.name || "this audience"}</p><p className="whitespace-pre-wrap">{chosen?.body?.replace(/\{\{(\d+)\}\}/g,(_,n)=>preview.person.params?.[Number(n)-1] || "[missing value]")}</p>{!preview.person.ready && <p role="alert">{preview.person.error || "A value is missing. Check the template’s field choices or fill the fields above."}</p>}</div>}
      <button type="button" className="btn-secondary" disabled={pending || !preview?.person?.ready || !settings?.test_phone} onClick={()=>run(db=>db.rpc("wa_queue_test",{p_template:template,p_params:preview.person.params,p_media:media || null}),"Test queued for your test number")}>Send test to me</button>
      <label className="label">Send at (India time, leave blank for next send window)<input className="input" type="datetime-local" value={at} onChange={e=>setAt(e.target.value)}/></label>
      <button className="btn-primary" disabled={pending || !template || !preview?.person?.ready || inputs.some(n=>!values[n]?.trim()) || (chosen?.header_type!=="none" && !chosen?.media_url && !media) || preview?.id!==segment || !preview?.count || !settings || (settings.test_mode && !settings.test_phone)} onClick={()=>{if(window.confirm(`Schedule this message for ${preview.count} eligible numbers?`))run(db=>db.rpc("wa_schedule",{p_segment:segment,p_template:template,p_values:values,p_media:media || null,p_at:at?new Date(at+"+05:30").toISOString():null}),"Broadcast scheduled");}}>Schedule {settings?.test_mode?"test broadcast":"broadcast"}</button>
      {broadcasts.map(r=><div key={r.key} className="flex flex-wrap items-center justify-between gap-3"><span>{r.title} · {new Date(r.run_at).toLocaleString("en-IN",{timeZone:"Asia/Kolkata"})} IST</span>{r.enabled && <button disabled={pending} className="btn-secondary" onClick={()=>run(db=>db.rpc("admin_set_automation",{p_key:r.key,p_campaign:r.campaign,p_enabled:false,p_template:r.template_key}),"Remaining sends cancelled")}>Cancel remaining sends</button>}</div>)}</>}
    {settings && <details><summary className="cursor-pointer py-3 font-semibold">Sending settings · {settings.test_mode?"Test mode":"Live mode"}</summary>
      <p>AiSensy key {configured?"configured":"missing"}</p>
      <form className="grid gap-3" onSubmit={e=>{e.preventDefault();const f=new FormData(e.currentTarget);const test=f.has("test");if(!test && settings.test_mode && !window.confirm("Allow messages to go to families?"))return;run(db=>db.from("wa_settings").update({test_mode:test,test_phone:f.get("phone")?"+91"+f.get("phone"):null,daily_cap:Number(f.get("cap")),weekly_cap:Number(f.get("weekly")),pause_optouts:Number(f.get("optouts")),pause_fail_pct:Number(f.get("failpct"))}).eq("id",true),"Settings saved");}}>
      <label><input name="test" type="checkbox" defaultChecked={settings.test_mode}/> Send only to my test number</label>
      <label className="label">My Indian WhatsApp number<input name="phone" type="tel" pattern="[6-9][0-9]{9}" className="input" defaultValue={settings.test_phone?.slice(-10)}/></label>
      <label className="label">Daily marketing limit per number<input name="cap" required type="number" min="1" max="10" className="input" defaultValue={settings.daily_cap}/></label>
      <label className="label">Weekly limit per number (all rules)<input name="weekly" required type="number" min="1" max="20" className="input" defaultValue={settings.weekly_cap ?? 4}/></label>
      <label className="label">Pause a rule after this many opt-outs<input name="optouts" required type="number" min="1" max="50" className="input" defaultValue={settings.pause_optouts ?? 3}/></label>
      <label className="label">Pause a rule when this % of sends fail (after 20 sends)<input name="failpct" required type="number" min="5" max="100" className="input" defaultValue={settings.pause_fail_pct ?? 30}/></label>
      <button disabled={pending} className="btn-secondary">Save settings</button></form></details>}
    <p role="status">{pending?"Working…":notice}</p>
  </div>;
}

export function DeliveryOptions({rule}) {
  const [notice,setNotice]=useState("");
  const [media,setMedia]=useState(rule.media_url || "");
  const [pending,start]=useTransition();
  const router=useRouter();
  return <details className="mt-3"><summary className="cursor-pointer py-2">Delivery options</summary>
    <form className="grid gap-3" onSubmit={e=>{e.preventDefault();const f=new FormData(e.currentTarget);start(async()=>{
      const {error}=await createClient().rpc("admin_wa_rule_options",{p_key:rule.key,p_test:f.has("test"),p_priority:Number(f.get("priority")),p_expiry:Number(f.get("expiry")),p_media:media || null});setNotice(error?.message || "Saved");router.refresh();
    });}}>
    <label><input type="checkbox" defaultChecked={rule.test_only} name="test"/> Send this rule only to my test number</label>
    <label className="label">Priority<select className="input" name="priority" defaultValue={rule.priority || 0}><option value="0">Normal</option><option value="1">High</option><option value="2">Highest</option></select></label>
    <label className="label">Expire after (hours)<input className="input" name="expiry" type="number" min="1" max="168" defaultValue={rule.expiry_hours || 24}/></label>
    <div><p className="label">Header for this rule (optional)</p><MediaPicker value={media} onChange={setMedia}/></div>
    <button className="btn-secondary" disabled={pending}>Save delivery options</button></form>
    {rule.custom && <button className="btn-secondary mt-2" disabled={pending} onClick={()=>start(async()=>{const {error}=await createClient().rpc("admin_wa_duplicate",{p_key:rule.key});setNotice(error?.message || "Copied as an off rule");router.refresh();})}>Duplicate rule</button>}
    <p role="status">{notice}</p></details>;
}

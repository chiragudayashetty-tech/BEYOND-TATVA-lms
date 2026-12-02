"use client";

import { useState, useTransition } from "react";
import { useRouter } from "next/navigation";
import { Card, Badge, StatCard } from "@/components/ui";
import { createClient } from "@/lib/supabase/client";
import { saveCustomRule, saveAutomation, deleteCustomRule } from "./actions";
import { isoToIst, istToIso, splitDelay, joinDelay } from "@/lib/custom-rules";


export default function Rules({ rules, templates, audiences, modules }) {
  const [editing,setEditing] = useState(null);
  const [revision,setRevision] = useState(0);
  const [notice,setNotice] = useState("");
  const [pending,start] = useTransition();
  const router = useRouter();
  const edit = rule => {setEditing(rule);setRevision(r=>r+1);};
  const run = operation => start(async()=>{try{const result=await operation();setNotice(result.error || "Saved");router.refresh();}catch{setNotice("Could not save. Please try again.");}});
  return <div className="space-y-4">
    <Card title="Your rules" action={<button className="btn-primary" onClick={()=>edit({})}>Create rule</button>}>
      <p className="text-sm text-muted">Choose a template, an audience and when to send. New rules start off. Quiet hours are always respected.</p>
      {!rules.length && <p className="mt-3 text-sm">No rules yet. Create your first rule to get started.</p>}
    </Card>
    <p role="status" className="text-sm">{notice}</p>
    {editing && <RuleEditor key={revision} rule={editing} templates={templates} audiences={audiences} modules={modules} close={()=>setEditing(null)} />}
    {rules.map(rule=><Card key={rule.key} title={rule.title} action={<Badge>{rule.enabled ? "On" : "Off"}</Badge>}>
      <p className="text-sm text-muted">Template: {templates.find(t=>t.key===rule.template_key)?.title || "Choose a template"}</p>
      <div className="mt-3 flex flex-wrap gap-2">
        <button className={rule.enabled?"btn-primary":"btn-secondary"} aria-pressed={rule.enabled} disabled={pending || !rule.template_key} onClick={()=>run(()=>saveAutomation(rule.key,rule.campaign,!rule.enabled,rule.template_key))}>{rule.enabled?"Turn off":"Turn on"}</button>
        {rule.custom && <><button className="btn-secondary" onClick={()=>edit(rule)}>Edit</button><button className="btn-secondary" disabled={pending} onClick={()=>run(()=>createClient().rpc("admin_wa_duplicate",{p_key:rule.key}))}>Duplicate</button><button className="btn-secondary" disabled={pending} onClick={()=>{if(window.confirm(`Delete “${rule.title}”?`))run(()=>deleteCustomRule(rule.key));}}>Delete</button></>}
        {!rule.custom && <p className="text-sm text-muted">Older rule. Turn it off here; create a new rule to replace it.</p>}
      </div>
      <p className="mt-3 text-sm text-muted">Last sent: coming soon</p>
      <RuleAnalytics ruleKey={rule.key} />
      <RuleTest rule={rule} template={templates.find(t=>t.key===rule.template_key)} />
    </Card>)}
  </div>;
}

function RuleEditor({rule,templates,audiences,modules,close}) {
  const delay=splitDelay(rule.delay_minutes || 0);
  const [draft,setDraft]=useState({title:"",template_key:"",segment_id:"",trigger:"access",aud_module:"",max_sends:"",test_only:false,send_values:{},...rule,amount:delay.amount,unit:delay.unit,runAt:isoToIst(rule.run_at)});
  const [notice,setNotice]=useState("");
  const [pending,start]=useTransition();
  const router=useRouter();
  const set=(key,value)=>setDraft(d=>({...d,[key]:value}));
  const supported=["access","module_open","date"].includes(draft.trigger);
  return <Card title={rule.key?"Edit rule":"Create rule"}><form className="space-y-4" onSubmit={e=>{
    e.preventDefault();
    if(!supported)return setNotice("This trigger is coming soon in the new editor. Your existing rule is unchanged.");
    const audience=audiences.find(a=>a.id===draft.segment_id);
    start(async()=>{try{
      const result=await saveCustomRule({...rule,key:rule.key || null,title:draft.title,template_key:draft.template_key,send_values:draft.send_values,segment_id:draft.segment_id,trigger:draft.trigger,aud_module:draft.trigger==="module_open"?Number(draft.aud_module):null,delay_minutes:draft.trigger==="date"?0:joinDelay(draft.amount,draft.unit),run_at:draft.trigger==="date"?istToIso(draft.runAt):null,recipient:audience?.recipient || "parent",aud_stage:audience?.stage || "any",aud_school:audience?.school || null,aud_grade:audience?.grade || null,aud_m0:audience?.m0 || null,max_sends:draft.max_sends===""?null:Number(draft.max_sends),from_hour:rule.from_hour ?? 9,to_hour:rule.to_hour ?? 21});
      if(!result.ok)return setNotice(result.error);
      const options=await createClient().rpc("admin_wa_rule_options",{p_key:result.key || rule.key,p_test:draft.test_only,p_priority:rule.priority || 0,p_expiry:rule.expiry_hours || 24,p_media:rule.media_url || null});
      if(options.error){router.refresh();return setNotice("Rule saved, but test mode could not be saved. Reopen the rule and check test mode before switching it on.");}
      router.refresh();close();
    }catch{setNotice("Could not save. Please try again.");}});
  }}>
    <fieldset disabled={pending} className="space-y-4">
      <label className="label">Rule name<input className="input" required maxLength={80} value={draft.title} onChange={e=>set("title",e.target.value)} /></label>
      <label className="label">Template<select className="input" required value={draft.template_key} onChange={e=>set("template_key",e.target.value)}><option value="">Choose a template</option>{templates.map(t=><option key={t.key} value={t.key}>{t.title}</option>)}</select></label>
      {(templates.find(t=>t.key===draft.template_key)?.params || []).filter(p=>p.startsWith("input:")).map(p=><label key={p} className="label">{p.slice(6)}<input className="input" required maxLength={60} value={draft.send_values?.[p.slice(6)] || ""} onChange={e=>set("send_values",{...draft.send_values,[p.slice(6)]:e.target.value})} /></label>)}
      <label className="label">Audience<select className="input" required value={draft.segment_id} onChange={e=>set("segment_id",e.target.value)}><option value="">Choose an audience</option>{audiences.map(a=><option key={a.id} value={a.id}>{a.name}</option>)}</select></label>
      <label className="label">Trigger<select className="input" value={draft.trigger} onChange={e=>set("trigger",e.target.value)}><option value="access">On enrolment</option><option value="module_open">When a module unlocks for their batch</option><option value="date">Once at a date and time</option><option disabled value="login">On login (coming soon)</option><option disabled value="weekly">Weekly on chosen days (coming soon)</option>{!supported && !["login","weekly"].includes(draft.trigger) && <option disabled value={draft.trigger}>Existing trigger: {draft.trigger}</option>}</select></label>
      {draft.trigger==="module_open" && <label className="label">Module<select className="input" required value={draft.aud_module} onChange={e=>set("aud_module",e.target.value)}><option value="">Choose a module</option>{modules.map(m=><option key={m.id} value={m.position}>Module {m.position}: {m.title}</option>)}</select></label>}
      {["access","module_open"].includes(draft.trigger) && <div className="grid grid-cols-2 gap-3"><label className="label">Wait before sending<input className="input" type="number" min="0" max="365" required value={draft.amount} onChange={e=>set("amount",e.target.value)} /></label><label className="label">Wait unit<select className="input" value={draft.unit} onChange={e=>set("unit",e.target.value)}><option value="minutes">Minutes</option><option value="hours">Hours</option><option value="days">Days</option></select></label></div>}
      {draft.trigger==="date" && <label className="label">Date and time (India time)<input className="input" type="datetime-local" required value={draft.runAt} onChange={e=>set("runAt",e.target.value)} /></label>}
      <label className="label">Max sends per person<input className="input" type="number" min="1" max="50" value={draft.max_sends ?? ""} onChange={e=>set("max_sends",e.target.value)} /></label>
      <label className="label">Repeat every N days (coming soon)<input disabled className="input" type="number" /></label>
      <label className="label">Stop when (coming soon)<select className="input" disabled><option>Enrols / module complete / quiz passed</option></select></label>
      <label className="flex min-h-11 items-center gap-2 text-sm"><input type="checkbox" checked={draft.test_only} onChange={e=>set("test_only",e.target.checked)} />Test mode: send only to my saved test number</label>
      <p className="text-sm text-muted">Quiet hours are respected. New rules send between 9am and 9pm India time. Preview and test a saved rule before switching it on.</p>
    </fieldset>
    <p role="status" className="text-sm">{notice}</p><div className="flex flex-wrap gap-2"><button className="btn-primary" disabled={pending || !supported}>Save rule</button><button type="button" className="btn-secondary" disabled={pending} onClick={close}>Cancel</button></div>
  </form></Card>;
}

function RuleAnalytics({ruleKey}) {
  const [stats,setStats]=useState(null);
  const [notice,setNotice]=useState("");
  const [pending,start]=useTransition();
  return <details className="mt-3"><summary className="cursor-pointer py-3 font-semibold">Rule analytics</summary><button className="btn-secondary" disabled={pending} onClick={()=>start(async()=>{try{const {data,error}=await createClient().rpc("wa_rule_stats",{p_rule:ruleKey});setStats(error?null:data);setNotice(error?"Rule analytics are coming soon.":"");}catch{setNotice("Could not load analytics. Please try again.");}})}>Load analytics</button>
    <p role="status" className="my-3 text-sm">{notice}</p>{<><div className="grid grid-cols-2 gap-3">{["sent","delivered","failed","skipped","converted"].map(key=><StatCard key={key} label={key[0].toUpperCase()+key.slice(1)} value={stats?.[key] ?? "—"} />)}</div></>}
  </details>;
}

function RuleTest({rule,template}) {
  const [preview,setPreview]=useState(null);
  const [notice,setNotice]=useState("");
  const [pending,start]=useTransition();
  return <div className="mt-3 space-y-3">
    <button className="btn-secondary" disabled={pending || !rule.segment_id || !template} onClick={()=>start(async()=>{setPreview(null);try{const {data,error}=await createClient().rpc("wa_preview",{p_segment:rule.segment_id,p_template:rule.template_key,p_values:rule.send_values || {}});setPreview(error?null:data);setNotice(error?"Could not preview. Please try again.":data?.error || "");}catch{setNotice("Could not preview. Please try again.");}})}>Preview with real student</button>
    <p className="text-xs text-muted">Shows an eligible person from the saved audience. Choosing a student and checking the full rule trigger are coming soon.</p>
    {preview?.params && <div className="rounded-xl bg-surface-2 p-3"><p className="font-semibold">{preview.name || "Audience preview"}</p><p className="whitespace-pre-wrap break-words">{template?.body?.replace(/\{\{(\d+)\}\}/g,(_,n)=>preview.params[Number(n)-1] || "[Missing value]")}</p></div>}
    <button className="btn-secondary" disabled={pending || !preview?.ready} onClick={()=>start(async()=>{try{const {error}=await createClient().rpc("wa_queue_test",{p_template:rule.template_key,p_params:preview.params,p_media:rule.media_url || null});setNotice(error?"Could not queue the test. Check your test number and template.":"Test queued for your saved test number.");}catch{setNotice("Could not queue the test. Please try again.");}})}>Send test</button><p role="status" className="text-sm">{notice}</p>
  </div>;
}

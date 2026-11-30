"use client";
import {useState,useTransition} from "react";
import {createClient} from "@/lib/supabase/client";

export default function WhatsAppPerson({studentId=null,leadId=null,tags=[],language=null}){
 const [items,setItems]=useState(tags||[]),[draft,setDraft]=useState(""),[lang,setLang]=useState(language||""),[status,setStatus]=useState("");
 const [pending,start]=useTransition();
 const add=()=>{const tag=draft.trim().toLowerCase();if(tag&&!/^[a-z0-9 _-]{1,30}$/.test(tag)){setStatus("Use up to 30 letters or numbers per tag");return}if(tag&&!items.includes(tag)&&items.length<10)setItems([...items,tag]);setDraft("")};
 return <div className="space-y-3"><p className="text-sm">Tags ({items.length}/10)</p><div className="flex flex-wrap gap-2">{items.map(tag=><button key={tag} type="button" className="btn-secondary min-h-11" onClick={()=>setItems(items.filter(x=>x!==tag))} aria-label={`Remove ${tag}`}>{tag} ×</button>)}</div>
  <div className="flex gap-2"><input className="input min-w-0 flex-1" maxLength={30} value={draft} onChange={e=>setDraft(e.target.value)} onKeyDown={e=>{if(e.key==="Enter"){e.preventDefault();add()}}} aria-label="New WhatsApp tag"/><button type="button" className="btn-secondary" disabled={items.length>=10} onClick={add}>Add tag</button></div>
  <label className="label">Language<select className="input" value={lang} onChange={e=>setLang(e.target.value)}><option value="">Not set</option><option value="en">English</option><option value="kn">Kannada</option></select></label>
  <button className="btn-primary" disabled={pending} onClick={()=>start(async()=>{const {error}=await createClient().rpc("admin_set_wa_person",{p_student:studentId,p_lead:leadId,p_tags:items,p_language:lang||null});setStatus(error?.message||"WhatsApp details saved")})}>Save WhatsApp details</button><p role="status">{status}</p>
 </div>;
}

"use client";
import { useState, useTransition } from "react";
import { saveTemplate } from "./actions";

const labels={"{student_first}":"Student first name","field:watched":"% of module watched","field:modules_done":"Modules done","field:points":"AI points","field:pending":"What is waiting","field:login":"Login email/phone","field:receipt":"Payment ID","field:amount":"Payment amount (₹)","field:invite":"Invite code","field:m0":"Module 0 status","field:module_label":"This week's module"};
export default function ApprovedText({message}){
 const [body,setBody]=useState(message.body||"");const [status,setStatus]=useState("");const [pending,start]=useTransition();
 return <div className="mt-3 space-y-2 text-sm">
  <p>{message.category} · {message.language==="kn"?"Kannada":"English"} · Header: {message.header_type||"none"}</p>
  <p>Blanks: {(message.params||[]).map((p,i)=>`{{${i+1}}} ${labels[p]|| (p.startsWith("input:")?`${p.slice(6)} (you type it)`:p)}`).join(" · ")||"None"}</p>
  <label className="label">Paste approved text<textarea className="input" rows={5} value={body} onChange={e=>setBody(e.target.value)}/></label>
  <button className="btn-secondary" disabled={pending||body===message.body} onClick={()=>start(async()=>{const r=await saveTemplate({...message,body});setStatus(r.ok?"Approved text saved":r.error)})}>Save approved text</button>
  <p role="status">{status}</p>
 </div>;
}

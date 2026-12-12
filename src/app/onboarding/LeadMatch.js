"use client";

import { useState } from "react";
import { CheckCircle2 } from "lucide-react";
import AuthShell from "@/components/AuthShell";
import FactLoader from "@/components/FactLoader";
import { createClient } from "@/lib/supabase/client";
import { track } from "@/lib/track-client";

// Sign-up when we already know the child from a workshop / website lead on this number (Chirag 2026-12-05):
// one card, Yes = done. Only details the lead is missing are asked. "Edit" opens the same short form filled in.
// "Someone else" goes to the normal Loki chat (and marks the number as siblings).
const post = (body) => fetch("/api/lead-match", { method: "POST", headers: { "content-type": "application/json" }, body: JSON.stringify(body) })
  .then((x) => x.json()).catch(() => ({ error: "No internet connection. Try again." }));

export default function LeadMatch({ matches, paid, next, onComplete, onSomeoneElse }) {
  const [form, setForm] = useState(null); // { m, all } — all: Edit (every field), else only the missing ones
  const [v, setV] = useState({});
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");

  const [consent, setConsent] = useState(null);
  function tick(m, name) {
    return <label className="mt-3 flex min-h-11 items-center gap-3 text-sm">
      <input type="checkbox" checked={consent === m.id} onChange={(e) => setConsent(e.target.checked ? m.id : null)} className="size-5 shrink-0 accent-primary" />
      <span>I&apos;m the parent or guardian and I agree to {name.trim().split(/\s+/)[0]} using Beyond Tatva.</span>
    </label>;
  }

  async function save(m, edits = {}) {
    if (consent !== m.id || busy) return;
    setBusy(true);
    setError("");
    const res = await post({ action: "use", lead_id: m.id, who: "parent", edits });
    if (res.error) { setBusy(false); return setError(res.error); }
    track("onboarding_completed", { role: "student", via: "lead_match", grade: Number(edits.grade || m.grade) || null });
    const supabase = createClient();
    await supabase.rpc("claim_purchases");
    await fetch("/api/guest-unlock", { method: "POST" }).catch(() => {});
    onComplete(edits.name || m.name, next ?? "/dashboard");
  }

  function yes(m) {
    if (m.ready) return save(m);
    open(m, false);
  }
  function open(m, all) {
    setConsent(null);
    setV({ name: all ? m.name : "", grade: m.grade ? String(m.grade) : "", school: m.school || "", parent: m.parent || "" });
    setForm({ m, all });
    setError("");
  }
  function submit(e) {
    e.preventDefault();
    const { m, all } = form;
    const edits = {};
    if ((all || !m.ready) && v.name.trim() && v.name.trim() !== m.name) edits.name = v.name.trim();
    if (v.grade && Number(v.grade) !== m.grade) edits.grade = Number(v.grade);
    if (v.school.trim() && v.school.trim() !== m.school) edits.school = v.school.trim();
    if (v.parent.trim() && v.parent.trim() !== m.parent) edits.parent = v.parent.trim();
    if (!(edits.grade || m.grade)) return setError("Pick the class.");
    if (!(edits.school || m.school)) return setError("Type the school name.");
    save(m, edits);
  }

  const show = (field) => form?.all || (field === "grade" ? !form?.m.grade : field === "school" ? !form?.m.school : false);

  return (
    <>
      {busy && <FactLoader title="Opening your course… please don't close this page." />}
      <AuthShell>
          {paid && <p className="mb-4 flex items-center gap-2 rounded-xl bg-success-soft p-3 text-sm font-semibold text-success"><CheckCircle2 className="h-5 w-5" /> Payment received</p>}
          <section className="bt-auth-card bt-rise p-5 sm:p-6">
            {!form ? (
              <>
                <h1 className="text-xl font-bold">{matches.length > 1 ? "Who is joining?" : "Is this your child?"}</h1>
                <p lang="kn" className="text-sm text-muted">{matches.length > 1 ? "ಯಾರು ಸೇರುತ್ತಿದ್ದಾರೆ?" : "ಇದು ನಿಮ್ಮ ಮಗುವೇ?"}</p>
                <div className="mt-4 space-y-3">
                  {matches.map((m) => (
                    <div key={m.id} className="rounded-2xl border-2 border-border p-4">
                      <p className="text-lg font-bold">We think we know {m.name.split(" ")[0]} already, from {m.school || "our workshop"}. Is this right?</p>
                      <p className="text-sm font-semibold">{m.name}</p>
                      <p className="text-sm text-muted">{[m.grade && `Class ${m.grade}`, m.school].filter(Boolean).join(" · ")}</p>
                      {tick(m, m.name)}
                      <button type="button" disabled={busy || consent !== m.id} onClick={() => yes(m)} className="btn-primary mt-3 min-h-12 w-full text-base">Yes, that&apos;s {matches.length > 1 ? m.name.split(" ")[0] : "right"}</button>
                      <button type="button" disabled={busy} onClick={() => open(m, true)} className="mt-1 min-h-11 w-full text-sm text-muted underline">Edit details</button>
                    </div>
                  ))}
                </div>
                <button type="button" disabled={busy} onClick={onSomeoneElse} className="mt-2 min-h-11 w-full text-sm font-medium text-primary">No, it&apos;s another child</button>
              </>
            ) : (
              <form onSubmit={submit} className="space-y-3">
                <h1 className="text-xl font-bold">{form.all ? "Check the details" : `Almost done, ${form.m.name.split(" ")[0]}`}</h1>
                {show("name") && <label className="block"><span className="label">Child&apos;s full name</span>
                  <input className="input" value={v.name} onChange={(e) => { setConsent(null); setV({ ...v, name: e.target.value }); }} autoComplete="off" /></label>}
                {show("grade") && <div><span className="label">Class</span>
                  <div className="grid grid-cols-3 gap-2">{["8", "9", "10"].map((g) => (
                    <button key={g} type="button" onClick={() => setV({ ...v, grade: g })} className={`min-h-12 rounded-xl border-2 text-lg font-bold ${v.grade === g ? "border-primary bg-primary-soft" : "border-border"}`}>{g}</button>
                  ))}</div></div>}
                {show("school") && <label className="block"><span className="label">School</span>
                  <input className="input" value={v.school} onChange={(e) => setV({ ...v, school: e.target.value })} placeholder="School name, town" autoComplete="off" /></label>}
                {form.all && <label className="block"><span className="label">Parent&apos;s name</span>
                  <input className="input" value={v.parent} onChange={(e) => setV({ ...v, parent: e.target.value })} placeholder={form.m.parent ? "" : "Leave empty to keep it"} autoComplete="name" /></label>}
                {tick(form.m, v.name.trim() || form.m.name)}
                <button disabled={busy || consent !== form.m.id} className="btn-primary min-h-12 w-full text-base">Save and open the course</button>
                <button type="button" onClick={() => { setConsent(null); setForm(null); }} className="min-h-11 w-full text-sm text-muted">Back</button>
              </form>
            )}
            {error && <p role="alert" className="mt-3 rounded-xl bg-danger-soft p-3 text-sm text-danger">{error}</p>}
          </section>
      </AuthShell>
    </>
  );
}

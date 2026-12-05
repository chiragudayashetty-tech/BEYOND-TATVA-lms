"use client";

import { useState } from "react";
import { CheckCircle2 } from "lucide-react";
import Logo from "@/components/Logo";
import WhatsAppIcon from "@/components/WhatsAppIcon";
import { createClient } from "@/lib/supabase/client";

export default function ConfirmNumber({ phone, next }) {
  const [sent, setSent] = useState(false);
  const [code, setCode] = useState("");
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");
  const [done, setDone] = useState(false);

  async function send() {
    setBusy(true);
    setError("");
    const { error } = await createClient().auth.signInWithOtp({ phone: `+91${phone}`, options: { shouldCreateUser: false, channel: "sms" } });
    setBusy(false);
    if (error) return setError(/rate|seconds|too many/i.test(error.message) ? "Please wait a minute, then send the code again." : "Couldn't send the code. Try again, or do it later.");
    setSent(true);
  }

  async function verify(e) {
    e.preventDefault();
    setBusy(true);
    setError("");
    const res = await fetch("/api/auth/phone-accounts", { method: "POST", headers: { "content-type": "application/json" },
      body: JSON.stringify({ action: "verify", phone: `91${phone}`, token: code }) }).then((x) => x.json()).catch(() => ({ error: "No internet connection." }));
    setBusy(false);
    if (res.error) return setError("That code didn't work. Check it, or send a new one.");
    setDone(true);
    window.setTimeout(() => window.location.assign(next), 1200);
  }

  return (
    <main className="grid min-h-dvh place-items-center bg-bg px-4 py-10">
      <div className="w-full max-w-md">
        <div className="mb-6 flex justify-center"><Logo /></div>
        <section className="card p-6">
          <div className="flex items-center gap-3 rounded-xl bg-success-soft p-3 text-sm text-success">
            <CheckCircle2 className="h-5 w-5 shrink-0" /> <span><b>Your course is open.</b> One last step.</span>
          </div>
          <h1 className="mt-5 text-xl font-semibold">Confirm your WhatsApp number</h1>
          <p className="mt-1 text-sm text-muted">So you can sign in on any phone later with <b>+91 {phone}</b>.</p>
          {done ? (
            <p className="mt-5 rounded-xl bg-success-soft p-3 text-sm text-success">Number confirmed ✓ Opening the course…</p>
          ) : !sent ? (
            <button type="button" disabled={busy} onClick={send} className="btn-primary mt-5 min-h-12 w-full"><WhatsAppIcon className="h-5 w-5" fill="#fff" /> {busy ? "Sending…" : "Send code on WhatsApp"}</button>
          ) : (
            <form onSubmit={verify} className="mt-5 space-y-3">
              <label className="label" htmlFor="code">6-digit code from WhatsApp</label>
              <input id="code" className="input text-center text-2xl tracking-widest" inputMode="numeric" autoComplete="one-time-code" maxLength={6}
                value={code} onChange={(e) => setCode(e.target.value.replace(/\D/g, ""))} autoFocus required />
              <button disabled={busy || code.length < 6} className="btn-primary min-h-12 w-full">{busy ? "Checking…" : "Confirm"}</button>
              <button type="button" disabled={busy} onClick={send} className="min-h-11 w-full text-sm text-muted">Send a new code</button>
            </form>
          )}
          {error && <p role="alert" className="mt-3 rounded-xl bg-danger-soft p-3 text-sm text-danger">{error}</p>}
          {!done && <a href={next} className="mt-4 block min-h-11 text-center text-sm text-muted hover:text-fg">Do it later, open the course</a>}
        </section>
      </div>
    </main>
  );
}

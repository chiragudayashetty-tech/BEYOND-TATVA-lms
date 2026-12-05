"use client";

import { useEffect, useState } from "react";
import { CheckCircle2, Loader2, Lock, MessageCircle, ShieldCheck, Tag } from "lucide-react";
import { isInApp } from "@/lib/android-app";
import PayLogos from "@/components/PayLogos";
import { createClient } from "@/lib/supabase/client";

function loadCheckout() {
  if (window.Razorpay) return Promise.resolve(true);
  return new Promise((resolve) => {
    const s = document.createElement("script");
    s.src = "https://checkout.razorpay.com/v1/checkout.js";
    s.onload = () => resolve(true);
    s.onerror = () => resolve(false);
    document.body.appendChild(s);
  });
}

async function post(url, body) {
  try {
    const r = await fetch(url, { method: "POST", headers: { "content-type": "application/json" }, body: JSON.stringify(body || {}) });
    return { ok: r.ok, data: await r.json().catch(() => ({})) };
  } catch {
    return { ok: false, data: { error: "No internet connection." } };
  }
}

export default function GuestPay({ title, price, enabled, whatsapp, paidPhone, paidId, paidDelayed }) {
  const [mobile, setMobile] = useState("");
  const [code, setCode] = useState("");
  const [coupon, setCoupon] = useState(null); // { code, price }
  const [couponError, setCouponError] = useState("");
  const [busy, setBusy] = useState(false);
  const [msg, setMsg] = useState(null); // { tone, text, paymentId? }
  // After paying we load a fresh /pay?paid=… page (iPhone Safari could crash re-rendering under the Razorpay window).
  const [paid] = useState(paidPhone ? { phone: paidPhone, paymentId: paidId, delayed: paidDelayed } : null);
  // The tab may also reload while the parent is in the UPI app: offer "already paid?" for that number.
  const [lastPhone, setLastPhone] = useState("");
  useEffect(() => {
    const t = window.setTimeout(() => {
      try {
        if (paidPhone) sessionStorage.removeItem("bt_pay_phone");
        else setLastPhone(sessionStorage.getItem("bt_pay_phone") || "");
      } catch {}
    }, 0);
    return () => window.clearTimeout(t);
  }, [paidPhone]);

  const waLink = (paymentId) => whatsapp
    ? `https://wa.me/${whatsapp}?text=${encodeURIComponent(paymentId ? `Hi! I paid for the Beyond Tatva course. Payment ID: ${paymentId}` : "Hi! I want to pay for the Beyond Tatva AI course.")}`
    : null;
  const amount = coupon?.price ?? price;

  async function applyCoupon(e) {
    e.preventDefault();
    setCouponError("");
    const c = code.trim().toUpperCase();
    if (!c) return;
    const { ok, data } = await post("/api/guest-order", { coupon: c, preview: true });
    if (!ok || !Number.isInteger(data.amount)) return setCouponError("That coupon code is not valid or has expired.");
    setCoupon({ code: c, price: data.amount / 100 });
  }

  const fail = (text, paymentId) => { setBusy(false); setMsg({ tone: "error", text, paymentId }); };

  async function pay() {
    if (isInApp()) return;
    if (!/^[6-9]\d{9}$/.test(mobile)) return setMsg({ tone: "error", text: "Enter your 10-digit WhatsApp number." });
    setBusy(true);
    setMsg(null);
    try { sessionStorage.setItem("bt_pay_phone", mobile); } catch {}
    if (!(await loadCheckout())) return fail("Couldn't load the payment window.");
    const { ok, data: order } = await post("/api/guest-order", { phone: mobile, coupon: coupon?.code });
    if (!ok && order.signin) { setBusy(false); return setMsg({ tone: "info", text: order.error, signin: order.signin }); }
    if (!ok) return fail(order.error || "Couldn't start the payment.");
    let failedReason = null;
    const rzp = new window.Razorpay({
      key: order.key_id,
      order_id: order.order_id,
      amount: order.amount,
      currency: order.currency,
      name: "Beyond Tatva",
      description: "AI course: full access",
      prefill: { contact: `+91${mobile}` },
      theme: { color: "#2563eb" },
      handler: async (resp) => {
        setMsg({ tone: "info", text: "Payment received. Saving it…" });
        // Razorpay only calls this after a successful payment. The phone often has no signal for a moment when it
        // comes back from the UPI app, so retry; if it still fails, the Razorpay webhook records the payment on
        // this number anyway. Only a real "not valid" answer from our server is shown as an error.
        let res = { ok: false, data: {} };
        for (let i = 0; i < 4; i++) {
          res = await post("/api/guest-verify", resp);
          if (res.ok || res.data.paid || (res.data.error && res.data.error !== "No internet connection.")) break;
          await new Promise((r) => window.setTimeout(r, 1500 * (i + 1)));
        }
        const { ok: saved, data } = res;
        const offline = !saved && !data.paid && (!data.error || data.error === "No internet connection.");
        if (saved || data.paid || offline) {
          // Claim token (only this browser has it): opens the account on the next page without a code first.
          try { if (data.claim) localStorage.setItem(`bt_claim_${resp.razorpay_payment_id}`, data.claim); } catch {}
          const q = new URLSearchParams({ paid: data.phone || mobile, id: resp.razorpay_payment_id });
          if (data.delayed || offline) q.set("delayed", "1");
          return window.location.replace(`/pay?${q}`);
        }
        fail(`${data.error || "We couldn't confirm the payment."} Don't worry, message us and we'll sort it out.`, resp.razorpay_payment_id);
      },
      modal: {
        ondismiss: () => {
          if (failedReason) return fail(`Payment failed: ${failedReason}. If money was deducted, it comes back automatically.`);
          setBusy(false);
          setMsg({ tone: "info", text: "Payment cancelled. No money was taken." });
        },
      },
    });
    rzp.on("payment.failed", (resp) => { failedReason = resp.error?.description || "please try again"; });
    rzp.open();
  }

  if (paid) return <PaidVerify paid={paid} help={waLink(paid.paymentId)} />;

  if (!enabled) {
    return (
      <div className="mt-4 rounded-xl bg-surface-2 p-4 text-sm">
        <p>Online payment is coming soon. Message us on WhatsApp and we&apos;ll help you.</p>
        {waLink() && <a href={waLink()} target="_blank" rel="noopener" className="btn-primary mt-3 w-full"><MessageCircle className="h-4 w-4" /> Message us on WhatsApp</a>}
      </div>
    );
  }

  const off = coupon ? price - coupon.price : 0;
  return (
    <>
      {lastPhone && (
        <a href={`/login?phone=${lastPhone}&next=${encodeURIComponent("/course")}`} className="mt-4 block rounded-xl bg-success-soft p-3 text-sm text-success">
          Already paid with <b>{lastPhone}</b>? <u>Continue to the course</u>
        </a>
      )}
      <section className="mt-5 rounded-xl border border-border p-4">
        <h2 className="text-xs font-semibold uppercase tracking-wide text-muted">Order summary</h2>
        <div className="mt-3 flex items-start justify-between gap-3 text-sm">
          <div><p className="font-semibold">{title}</p><p className="text-xs text-muted">Full course · one-time payment</p></div>
          <span className="font-semibold">₹{price}</span>
        </div>
        {coupon && (
          <div className="mt-2 flex items-center justify-between text-sm text-success">
            <span className="flex items-center gap-1.5"><Tag className="h-3.5 w-3.5" /> Coupon {coupon.code}
              <button type="button" onClick={() => { setCoupon(null); setCode(""); }} className="text-xs text-muted underline">Remove</button></span>
            <span>−₹{off}</span>
          </div>
        )}
        <div className="mt-3 flex items-center justify-between border-t border-border pt-3">
          <span className="font-semibold">Total <span className="text-xs font-normal text-muted">(incl. GST)</span></span>
          <span className="text-xl font-bold">₹{amount}</span>
        </div>
      </section>

      {!coupon && (
        <form onSubmit={applyCoupon} className="mt-3 flex gap-2">
          <input className="input min-w-0 flex-1 uppercase placeholder:normal-case" value={code} onChange={(e) => setCode(e.target.value)} placeholder="Coupon code" autoComplete="off" aria-label="Coupon code" />
          <button className="btn-secondary">Apply</button>
        </form>
      )}
      {couponError && <p role="alert" className="mt-2 text-sm text-danger">{couponError}</p>}

      <label className="mt-5 block">
        <span className="label">WhatsApp number</span>
        <div className="relative">
          <img src="/pay/whatsapp.svg" alt="" className="pointer-events-none absolute left-3 top-1/2 h-6 w-6 -translate-y-1/2" />
          <span className="pointer-events-none absolute left-11 top-1/2 -translate-y-1/2 text-lg text-muted">+91</span>
          <input className="input !pl-[5.25rem] text-lg" type="tel" inputMode="numeric" maxLength={10} value={mobile} onChange={(e) => setMobile(e.target.value.replace(/\D/g, "").slice(0, 10))} placeholder="10-digit number" autoComplete="tel-national" required />
        </div>
        <span className="mt-1 block text-xs text-muted">Your login and course updates come on this number.</span>
      </label>

      <button onClick={pay} disabled={busy} className="btn-primary mt-4 w-full !py-3 text-base">{busy ? <Loader2 className="h-4 w-4 animate-spin" /> : <Lock className="h-4 w-4" />} {busy ? "Opening payment…" : `Pay ₹${amount}`}</button>
      <p className="mt-2 text-center text-xs text-muted">By paying, the parent or guardian confirms they accept our <a href="/terms" target="_blank" rel="noopener" className="font-medium text-primary underline">Terms</a>, <a href="/privacy" target="_blank" rel="noopener" className="font-medium text-primary underline">Privacy policy</a> and <a href="/refund-policy" target="_blank" rel="noopener" className="font-medium text-primary underline">Refund policy</a>.</p>
      {msg && (
        <div role={msg.tone === "error" ? "alert" : "status"} className={`mt-3 rounded-xl p-3 text-sm ${msg.tone === "error" ? "bg-danger-soft text-danger" : "bg-surface-2 text-muted"}`}>
          <p>{msg.text}{msg.paymentId && <> Payment ID: <b>{msg.paymentId}</b></>}</p>
          {msg.signin && <a href={msg.signin} className="btn-primary mt-3 w-full">Sign in and open the course</a>}
          {msg.tone === "error" && waLink(msg.paymentId) && <a href={waLink(msg.paymentId)} target="_blank" rel="noopener" className="btn-secondary mt-3 w-full"><MessageCircle className="h-4 w-4" /> Get help on WhatsApp</a>}
        </div>
      )}

      <PayLogos className="mt-5" />
      <p className="mt-3 flex items-center justify-center gap-1.5 text-xs text-muted"><ShieldCheck className="h-3.5 w-3.5" /> 100% secure payment by Razorpay</p>
    </>
  );
}

// After paying on /pay (Chirag 2026-12-05): straight to the student's details, no code and no password first.
// With the claim token from guest-verify, /api/guest-account opens a new account on the paid number and this
// browser signs in; onboarding then unlocks this payment (/api/guest-unlock) and asks for the WhatsApp code
// last (/confirm-number). No token (other device, delayed payment) or a number that already has an account:
// the old way, sign in with this number and a WhatsApp code; the payment unlocks by itself.
function PaidVerify({ paid, help }) {
  const signin = `/login?phone=${paid.phone}&paid=1&next=${encodeURIComponent("/course")}`;
  const [state, setState] = useState("start"); // start | opening | signin
  const [error, setError] = useState("");

  useEffect(() => {
    let claim = null;
    try { claim = localStorage.getItem(`bt_claim_${paid.paymentId}`); } catch {}
    if (!claim) {
      queueMicrotask(() => setState("signin"));
      const t = window.setTimeout(() => window.location.assign(signin), 8000);
      return () => window.clearTimeout(t);
    }
    let on = true;
    (async () => {
      setState("opening");
      const res = await fetch("/api/guest-account", { method: "POST", headers: { "content-type": "application/json" },
        body: JSON.stringify({ payment_id: paid.paymentId, claim }) }).then((x) => x.json()).catch(() => ({ error: "No internet connection." }));
      if (!on) return;
      if (res.exists) { try { localStorage.removeItem(`bt_claim_${paid.paymentId}`); } catch {} return setState("signin"); }
      if (res.error || !res.password) { setError(res.error || "Couldn't set up the account."); return setState("signin"); }
      const { error: e } = await createClient().auth.signInWithPassword({ phone: res.phone, password: res.password });
      if (e) { setError("Couldn't sign you in automatically."); return setState("signin"); }
      try { localStorage.removeItem(`bt_claim_${paid.paymentId}`); } catch {}
      window.location.assign(`/onboarding?next=${encodeURIComponent("/confirm-number?next=/course")}`);
    })();
    return () => { on = false; };
  }, [paid.paymentId, signin]);

  const steps = state === "signin"
    ? ["Sign in with this number", "Add the student's details", "The course opens"]
    : ["Add the student's details", "The course opens"];
  return (
    <div className="mt-5">
      <div className="rounded-2xl bg-success-soft p-5 text-center">
        <CheckCircle2 className="mx-auto h-10 w-10 text-success" />
        <p className="mt-2 text-lg font-semibold text-success">{paid.delayed ? "Payment received" : "Payment successful"}</p>
        <p className="mt-1 text-sm text-muted">{paid.delayed ? "Your bank is confirming it. That's normal and takes a minute." : "Your money is safe with us."}</p>
      </div>
      <div className="mt-4 rounded-2xl border border-border p-4 text-center">
        <p className="text-xs uppercase tracking-wide text-muted">Course saved on</p>
        <p className="mt-1 text-2xl font-bold tracking-wide">+91 {paid.phone}</p>
        <p className="mt-1 text-xs text-muted">Don&apos;t worry if you close this page. Sign in with this number any time and the course is there.</p>
      </div>
      <ol className="mt-4 space-y-2 text-sm">
        {steps.map((s, i) => (
          <li key={s} className="flex items-center gap-3"><span className="grid h-6 w-6 shrink-0 place-items-center rounded-full bg-primary text-xs font-semibold text-white">{i + 1}</span>{s}</li>
        ))}
      </ol>
      {error && <p className="mt-3 text-sm text-danger">{error}</p>}
      {state === "signin"
        ? <a href={signin} className="btn-primary mt-5 w-full !py-3 text-base">Continue</a>
        : <p className="mt-5 flex items-center justify-center gap-2 text-sm text-muted"><Loader2 className="h-4 w-4 animate-spin" /> Getting things ready…</p>}
      <p className="mt-4 text-center text-xs text-subtle">Payment ID {paid.paymentId}</p>
      {help && <a href={help} target="_blank" rel="noopener" className="mt-2 block text-center text-xs text-primary underline">Wrong number or need help? WhatsApp us</a>}
    </div>
  );
}

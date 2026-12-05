"use client";

import { useActionState, useState, useTransition } from "react";
import { ExternalLink, Plus, RefreshCw, Trash2, Undo2, UserCheck } from "lucide-react";
import FormStatus from "@/components/FormStatus";
import { addEnrollment, approveSuggestion, assignEnrollment, deleteEnrollment, fetchPayDetails, revokeEnrollment } from "../actions";
import { ActionButton } from "../StudioAction";

export function AddEnrollment() {
  const [state, action, pending] = useActionState(addEnrollment, null);
  return (
    <form action={action} className="grid gap-3 sm:grid-cols-2">
      <label><span className="label">Student&apos;s email</span><input name="email" type="email" className="input" placeholder="kid@gmail.com" /></label>
      <label><span className="label">Parent&apos;s phone</span><input name="phone" type="tel" inputMode="numeric" className="input" placeholder="98450 12345" /></label>
      <label><span className="label">Student&apos;s name</span><input name="student" className="input" placeholder="Optional" /></label>
      <label><span className="label">Amount paid (₹)</span><input name="amount" type="number" min={0} step="0.01" className="input" placeholder="999" /></label>
      <label className="sm:col-span-2"><span className="label">Payment reference</span><input name="reference" className="input" placeholder="UPI ref / receipt no. (optional, prevents adding it twice)" /></label>
      <div className="flex flex-wrap items-center gap-3 sm:col-span-2">
        <button disabled={pending} className="btn-primary"><Plus className="h-4 w-4" /> {pending ? "Adding…" : "Add enrollment"}</button>
        <FormStatus state={state} />
      </div>
      <p className="text-xs text-muted sm:col-span-2">For UPI, cash or school payments. The course unlocks when the student logs in with this phone (or it&apos;s their parent&apos;s phone on the account). New to the app? They sign up with that number, fill in their details, and it unlocks.</p>
    </form>
  );
}

export function RevokeButton({ reference, amountPaise }) {
  const [pending, start] = useTransition();
  const [state, setState] = useState(null);
  const online = typeof reference === "string" && reference.startsWith("pay_");
  const rupees = amountPaise != null ? `₹${(amountPaise / 100).toLocaleString("en-IN")}` : "the full amount";
  // Razorpay hasn't enabled refunds through the API on this account yet, so website payments are refunded
  // in the Razorpay dashboard; the refund webhook then removes access on its own.
  if (online) {
    return (
      <div className="flex flex-col items-end gap-1">
        <a href={`https://dashboard.razorpay.com/app/payments/${encodeURIComponent(reference)}`} target="_blank" rel="noopener noreferrer" className="btn-ghost px-2 py-1 text-xs text-danger">
          <ExternalLink className="h-3.5 w-3.5" /> Refund {rupees} in Razorpay
        </a>
        <p className="max-w-56 text-right text-xs text-muted">Access is removed automatically once Razorpay finishes the refund.</p>
      </div>
    );
  }
  const ask = () => {
    if (!confirm("Remove access? Return the money yourself first (UPI/cash). This removes the course from the student's account.")) return;
    start(async () => setState(await revokeEnrollment(reference)));
  };
  return (
    <div className="flex flex-col items-end gap-1">
      <button disabled={pending} onClick={ask} className="btn-ghost px-2 py-1 text-xs text-danger">
        <Undo2 className="h-3.5 w-3.5" /> {pending ? "Removing…" : "Remove access"}
      </button>
      <FormStatus state={state} />
    </div>
  );
}

export function ApproveButton({ purchaseId, studentName }) {
  return (
    <ActionButton action={approveSuggestion} args={[purchaseId]} busy="Unlocking…" className="btn-primary px-3 py-1 text-xs"
      confirm={`Unlock the course for ${studentName}? Only the parent's phone matched, so check with the family first.`}>
      <UserCheck className="h-3.5 w-3.5" /> Approve {studentName}
    </ActionButton>
  );
}

export function AssignForm({ purchaseId, students }) {
  const [state, action, pending] = useActionState(assignEnrollment, null);
  return (
    <form action={action} className="flex flex-wrap items-center gap-2">
      <input type="hidden" name="purchase" value={purchaseId} />
      <select name="student" className="input w-44 py-0 text-xs" required defaultValue="">
        <option value="" disabled>Give to student…</option>
        {students.map((s) => <option key={s.id} value={s.id}>{s.full_name}{s.guardian_phone ? ` · ${s.guardian_phone.slice(-4)}` : ""}</option>)}
      </select>
      <button disabled={pending} className="btn-secondary px-2 py-1 text-xs"><UserCheck className="h-3.5 w-3.5" /> Unlock</button>
      {state && !state.ok && <FormStatus state={state} />}
    </form>
  );
}

export function DeleteEnrollmentButton({ id, name, claimed }) {
  return (
    <ActionButton action={deleteEnrollment} args={[id]} busy="Deleting…" className="btn-ghost px-2 py-1 text-xs text-danger"
      confirm={`Delete the enrollment for ${name}?${claimed ? " They lose course access." : ""} No money is refunded. This can't be undone.`}>
      <Trash2 className="h-3.5 w-3.5" /> Delete
    </ActionButton>
  );
}

export function FetchDetailsButton() {
  return (
    <ActionButton action={fetchPayDetails} args={[]} busy="Fetching…" className="btn-secondary min-h-11 px-3">
      <RefreshCw className="h-4 w-4" /> Get payment details from Razorpay
    </ActionButton>
  );
}

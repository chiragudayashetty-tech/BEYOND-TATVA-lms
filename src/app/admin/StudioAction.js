"use client";

import { useState, useTransition } from "react";
import FormStatus from "@/components/FormStatus";

const OFFLINE = { ok: false, error: "Couldn't reach the server. Check the connection and try again." };

// One way to run a Studio action from a button: an optional "Are you sure?", a pending state, and the
// result (or the error) kept for <FormStatus>, so nothing fails silently.
export function useStudioAction() {
  const [pending, start] = useTransition();
  const [state, setState] = useState(null);
  const run = (call, { confirm: question } = {}) => {
    if (question && !window.confirm(question)) return;
    setState(null);
    start(async () => {
      try {
        setState(await call());
      } catch {
        setState(OFFLINE);
      }
    });
  };
  return { pending, state, run, setState };
}

// Delete with a safety net: one "Delete …?" and, when students have progress, tries or hand-ins on it,
// typing its exact name (the server checks the name too: deleteChecked in actions.js).
// Returns null when cancelled, else the action's result.
export async function deleteFlow(label, call) {
  if (!window.confirm(`Delete ${label}?`)) return null;
  let result = await call(undefined);
  if (result?.needsName) {
    const typed = window.prompt(result.error);
    if (typed == null) return null;
    result = await call(typed);
  }
  return result;
}

// Delete button for content students may have data on (module, lesson, quiz, assignment).
// action(typed) calls the delete Server Action; errors show next to the button.
export function DeleteButton({ label, action, children, className = "btn-ghost px-3 py-2 text-danger" }) {
  const { pending, state, run } = useStudioAction();
  return (
    <span className="inline-flex flex-wrap items-center gap-2">
      <button type="button" disabled={pending} className={className} onClick={() => run(() => deleteFlow(label, action))}>
        {pending ? "Deleting…" : children}
      </button>
      {state && !state.ok && <FormStatus state={state} />}
    </span>
  );
}

// A button for one Studio action, with its result shown next to it. `action` is a Server Action
// (it can be passed straight from a Server Component), called with `args`.
export function ActionButton({ action, args = [], confirm, children, busy = "Saving…", className = "btn-secondary", hideSuccess = false }) {
  const { pending, state, run } = useStudioAction();
  return (
    <span className="inline-flex flex-wrap items-center gap-2">
      <button type="button" disabled={pending} className={className} onClick={() => run(() => action(...args), { confirm })}>
        {pending ? busy : children}
      </button>
      {state && !(hideSuccess && state.ok) && <FormStatus state={state} />}
    </span>
  );
}

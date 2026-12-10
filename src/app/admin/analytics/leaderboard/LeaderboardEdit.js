"use client";

import { useActionState, useTransition } from "react";
import { adjustPoints, removeAdjustment, setHidden } from "./actions";

const when = (v) => new Date(v).toLocaleDateString("en-IN", { timeZone: "Asia/Kolkata", day: "numeric", month: "short" });

// Per-student edit panel: hide/show on the board, give or take bonus points, undo a past change.
export default function LeaderboardEdit({ row, adjustments }) {
  const [state, submit, saving] = useActionState(adjustPoints, null);
  const [pending, start] = useTransition();
  const busy = saving || pending;
  return (
    <details className="group">
      <summary className="btn-secondary min-h-11 cursor-pointer list-none">Edit</summary>
      <div className="mt-2 w-72 space-y-3 rounded-xl border border-border bg-surface p-3 text-left shadow-lg">
        <button type="button" className="btn-secondary min-h-11 w-full" disabled={busy}
          onClick={() => start(async () => { const r = await setHidden(row.student_id, !row.hidden); if (!r.ok) alert(r.error); })}>
          {row.hidden ? "Show on leaderboard" : "Hide from leaderboard"}
        </button>
        <form action={submit} className="space-y-2">
          <input type="hidden" name="student" value={row.student_id} />
          <label className="label">Bonus points (use − to take away)
            <input name="points" type="number" min="-1000" max="1000" step="1" required className="input mt-1" placeholder="e.g. 50 or -20" />
          </label>
          <label className="label">Reason
            <input name="reason" required minLength={3} maxLength={200} className="input mt-1" placeholder="e.g. Won the class quiz" />
          </label>
          <button className="btn-primary min-h-11 w-full" disabled={busy}>{saving ? "Saving…" : "Save points"}</button>
          {state && !state.ok && <p className="text-sm text-danger" role="alert">{state.error}</p>}
          {state?.ok && <p className="text-sm text-success" role="status">Saved.</p>}
        </form>
        {adjustments.length > 0 && <ul className="space-y-1 border-t border-border pt-2 text-xs">
          {adjustments.map((a) => <li key={a.id} className="flex items-center gap-2">
            <span className={`w-12 shrink-0 font-semibold tabular-nums ${a.points > 0 ? "text-success" : "text-danger"}`}>{a.points > 0 ? `+${a.points}` : a.points}</span>
            <span className="min-w-0 flex-1 truncate" title={a.reason}>{a.reason} · {when(a.created_at)}</span>
            <button type="button" className="min-h-11 px-2 text-muted hover:text-danger" disabled={busy} aria-label={`Undo ${a.points} points`}
              onClick={() => start(async () => { const r = await removeAdjustment(a.id); if (!r.ok) alert(r.error); })}>Undo</button>
          </li>)}
        </ul>}
      </div>
    </details>
  );
}

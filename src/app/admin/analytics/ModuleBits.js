import { MODULE_STATUS, STATUS_ORDER, pct } from "@/lib/analytics";

// One bar split into Finished / Watching / Stopped / Not started, with counts and % underneath.
// counts: { finished, watching, stopped, not_started }; total = students who can open the module.
export function StatusBar({ counts, total }) {
  return (
    <div>
      <div className="flex h-3 overflow-hidden rounded-full bg-surface-2" role="img"
        aria-label={STATUS_ORDER.map((k) => `${MODULE_STATUS[k].label} ${counts[k] ?? 0}`).join(", ")}>
        {STATUS_ORDER.map((k) => (counts[k] ?? 0) > 0 && (
          <div key={k} className={MODULE_STATUS[k].bar} style={{ width: `${((counts[k] ?? 0) / Math.max(total, 1)) * 100}%` }} />
        ))}
      </div>
      <dl className="mt-3 grid grid-cols-2 gap-x-4 gap-y-2 text-sm sm:grid-cols-4">
        {STATUS_ORDER.map((k) => (
          <div key={k} className="flex items-center gap-2">
            <span aria-hidden className={`h-2.5 w-2.5 shrink-0 rounded-full ${MODULE_STATUS[k].bar}`} />
            <dt className="text-muted">{MODULE_STATUS[k].label}</dt>
            <dd className="ml-auto font-semibold tabular-nums sm:ml-0">
              {counts[k] ?? 0}<span className="ml-1 text-xs font-normal text-muted">{pct(counts[k] ?? 0, total) ?? 0}%</span>
            </dd>
          </div>
        ))}
      </dl>
    </div>
  );
}

// Drop-off bars: the share of a lesson's starters who watched each tenth of the video.
export function DropOff({ values, title }) {
  return (
    <div>
      <div className="flex h-14 items-end gap-1" role="img" aria-label={`${title}: share of starters still watching at each tenth of the video: ${values.join("%, ")}%`}>
        {values.map((v, i) => (
          <div key={i} className="flex-1 rounded-t bg-primary/80" style={{ height: `${Math.max(v, 2)}%` }} title={`${i * 10}–${i * 10 + 10}% of the video: ${v}% of starters`} />
        ))}
      </div>
      <div className="mt-1 flex justify-between text-[11px] text-subtle"><span>Start</span><span>End of video</span></div>
    </div>
  );
}

// "12 of 40 · 30%" with a thin bar, for quiz / assignment / PDF summaries.
export function Share({ label, n, of, hint }) {
  const p = pct(n, of) ?? 0;
  return (
    <div className="min-w-0">
      <div className="flex items-baseline justify-between gap-2 text-sm">
        <span className="truncate text-muted">{label}</span>
        <span className="shrink-0 font-semibold tabular-nums">{n}<span className="font-normal text-muted"> of {of} · {p}%</span></span>
      </div>
      <div className="mt-1.5 h-1.5 overflow-hidden rounded-full bg-surface-2"><div className="h-full rounded-full bg-primary" style={{ width: `${p}%` }} /></div>
      {hint && <p className="mt-1 text-xs text-muted">{hint}</p>}
    </div>
  );
}

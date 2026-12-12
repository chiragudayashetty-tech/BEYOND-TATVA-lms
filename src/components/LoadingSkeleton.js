// Studio route boundaries show the page shape immediately while data loads.
export function LoadingState({ label = "page", shape = "cards" }) {
  const block = "bt-skeleton rounded-2xl bg-border/50";
  return (
    <div className="bt-loading-in min-h-screen" role="status" aria-live="polite">
      <span className="sr-only">Loading {label}…</span>
      <div className="fixed inset-x-0 top-0 z-50 h-0.5 overflow-hidden bg-primary/15">
        <div className="bt-bar h-full w-2/5 motion-safe:animate-[nav-progress_1s_ease-in-out_infinite]" />
      </div>
      <div aria-hidden="true" className="mx-auto w-full max-w-5xl px-4 py-6">
        <div className={`${block} h-14`} />
        <div className={`${block} mt-6 h-8 w-2/3 max-w-sm`} />
        <div className={`${block} mt-2 h-4 w-1/2 max-w-xs`} />
        {shape === "stats" && <div className="mt-6 grid grid-cols-2 gap-3 lg:grid-cols-4">
          {[0, 1, 2, 3].map((n) => <div key={n} className={`${block} h-20`} />)}
        </div>}
        {shape === "detail" ? <div className="mt-6 grid gap-4 lg:grid-cols-[1fr_2fr]">
          <div className={`${block} h-48`} /><div className={`${block} h-72`} />
        </div> : shape === "cards" ? <div className="mt-6 grid gap-4 sm:grid-cols-2 lg:grid-cols-3">
          {[0, 1, 2, 3, 4, 5].map((n) => <div key={n} className={`${block} h-36`} />)}
        </div> : <div className="mt-6 space-y-3">
          {shape === "table" && <div className={`${block} h-10 w-1/2`} />}
          {[0, 1, 2, 3, 4].map((n) => <div key={n} className={`${block} ${shape === "list" ? "h-20" : "h-12"}`} />)}
        </div>}
      </div>
    </div>
  );
}

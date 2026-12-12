import FactLoader from "./FactLoader";

// Keep the page padding and top progress indicator while the student route streams.
export function LoadingFrame({ label }) {
  return (
    <div className="grid min-h-dvh w-full place-items-center px-4 py-6">
      <div aria-hidden="true" className="fixed inset-x-0 top-0 h-0.5 overflow-hidden bg-primary/15">
        <div className="bt-bar h-full w-2/5 motion-safe:animate-[nav-progress_1s_ease-in-out_infinite]" />
      </div>
      <FactLoader inline retry label={label} />
    </div>
  );
}

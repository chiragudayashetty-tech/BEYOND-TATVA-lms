import Logo from "@/components/Logo";
import { Award, LineChart, MessageCircle, Sparkles } from "lucide-react";

// Shared frame for sign-in, sign-up chat and checkout (2026-12-09): soft lavender wave background with a few
// floating shapes, a brand panel on wide screens and one centred card. Only transform/opacity animate
// (GPU-composited, no blur filters), so it stays smooth on low-end Android phones; reduced motion turns it off.
const POINTS = [
  [Sparkles, "Learn AI step by step", "Short lessons made for school students"],
  [LineChart, "See your progress", "Every lesson you finish is saved"],
  [Award, "Earn a certificate", "When you finish the course"],
  [MessageCircle, "Help on WhatsApp", "Ask us when you get stuck"],
];

export function AuthBackdrop() {
  return (
    <div className="bt-auth-bg" aria-hidden="true">
      <svg className="bt-auth-wave" viewBox="0 0 1440 420" preserveAspectRatio="none">
        <path d="M0 0h1440v250c-160 70-330 110-520 60S560 170 380 210 120 330 0 300Z" fill="url(#bt-wave)" />
        <defs>
          <linearGradient id="bt-wave" x1="0" y1="0" x2="1" y2="1">
            <stop offset="0" stopColor="#7c6cf2" />
            <stop offset="1" stopColor="#a594ff" />
          </linearGradient>
        </defs>
      </svg>
      <i className="bt-shape bt-shape-dot" />
      <i className="bt-shape bt-shape-ring" />
      <i className="bt-shape bt-shape-tri" />
      <i className="bt-shape bt-shape-teal" />
    </div>
  );
}

export default function AuthShell({ children, wide = false, aside = true, headline, sub }) {
  return (
    <main className="relative min-h-dvh overflow-hidden bg-bg">
      <AuthBackdrop />
      <div className={`relative z-10 mx-auto grid min-h-dvh w-full items-center gap-10 px-4 py-8 sm:py-12 ${aside ? "max-w-6xl lg:grid-cols-[1fr_minmax(0,28rem)] lg:px-8" : "max-w-md"}`}>
        {aside && (
          <section className="bt-rise hidden rounded-[2rem] bg-gradient-to-br from-[#7c6cf2] to-[#4f46e5] p-10 text-white shadow-2xl shadow-indigo-900/20 lg:block">
            <div className="inline-flex rounded-2xl bg-surface/95 px-3 py-1 shadow-lg shadow-indigo-900/10"><Logo /></div>
            <h2 className="mt-8 text-5xl font-bold leading-[1.1]">{headline ?? <>Learn AI.<br /><span className="text-[#ffe27a]">Build your future.</span></>}</h2>
            <p className="mt-4 max-w-md text-lg text-white/85">{sub ?? "The AI course for school students in Karnataka, in simple English with Kannada help."}</p>
            <ul className="mt-8 grid max-w-lg grid-cols-2 gap-3">
              {POINTS.map(([Icon, t, d], i) => (
                <li key={t} className="bt-rise rounded-2xl bg-surface/95 p-4 text-fg shadow-xl shadow-indigo-900/10" style={{ animationDelay: `${120 + i * 70}ms` }}>
                  <span className="grid h-9 w-9 place-items-center rounded-xl bg-primary-soft text-primary"><Icon className="h-5 w-5" /></span>
                  <p className="mt-3 text-sm font-semibold">{t}</p>
                  <p className="text-xs text-muted">{d}</p>
                </li>
              ))}
            </ul>
          </section>
        )}
        <div className={`mx-auto w-full ${wide ? "max-w-lg" : "max-w-md"}`}>
          <div className={`mb-6 flex justify-center ${aside ? "lg:hidden" : ""}`}>
            <span className="inline-flex rounded-2xl bg-surface/95 px-3 py-1 shadow-lg shadow-indigo-900/10"><Logo /></span>
          </div>
          {children}
        </div>
      </div>
    </main>
  );
}

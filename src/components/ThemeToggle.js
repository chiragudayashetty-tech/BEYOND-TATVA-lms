"use client";

import { Moon, Sun } from "lucide-react";
import { useSyncExternalStore } from "react";

// The theme lives on <html class="dark"> (set before first paint in layout.js); watch it there.
const watchTheme = (cb) => {
  const mo = new MutationObserver(cb);
  mo.observe(document.documentElement, { attributes: true, attributeFilter: ["class"] });
  return () => mo.disconnect();
};
const isDark = () => document.documentElement.classList.contains("dark");

export function useTheme() {
  const dark = useSyncExternalStore(watchTheme, isDark, () => false);
  // Smooth switch (2026-12-09): the new theme grows out of the tapped button as a circle (View Transitions,
  // one GPU snapshot, no per-element transitions). Old browsers and reduced motion switch instantly.
  const toggle = (e) => {
    const next = !isDark();
    const apply = () => {
      document.documentElement.classList.toggle("dark", next);
      try { localStorage.setItem("theme", next ? "dark" : "light"); } catch {}
    };
    const reduce = window.matchMedia?.("(prefers-reduced-motion: reduce)").matches;
    if (!document.startViewTransition || reduce) return apply();
    const r = e?.currentTarget?.getBoundingClientRect?.();
    const x = r ? r.left + r.width / 2 : innerWidth / 2, y = r ? r.top + r.height / 2 : 0;
    const end = Math.hypot(Math.max(x, innerWidth - x), Math.max(y, innerHeight - y));
    const t = document.startViewTransition(apply);
    t.ready.then(() => document.documentElement.animate(
      { clipPath: [`circle(0px at ${x}px ${y}px)`, `circle(${end}px at ${x}px ${y}px)`] },
      { duration: 450, easing: "cubic-bezier(.22,1,.36,1)", pseudoElement: "::view-transition-new(root)" },
    )).catch(() => {});
  };
  return [dark, toggle];
}

export default function ThemeToggle({ className = "" }) {
  const [dark, toggle] = useTheme();
  return (
    <button onClick={toggle} aria-label={dark ? "Switch to light mode" : "Switch to dark mode"}
      className={`grid h-11 w-11 place-items-center rounded-2xl border border-border/70 bg-surface shadow-sm text-muted transition hover:text-fg ${className}`}>
      <span key={dark ? "sun" : "moon"} className="bt-icon-spin">{dark ? <Sun className="h-[18px] w-[18px]" /> : <Moon className="h-[18px] w-[18px]" />}</span>
    </button>
  );
}

// Labelled switch for settings pages.
export function ThemeSwitch() {
  const [dark, toggle] = useTheme();
  return (
    // 44×44 tap area around the 44×24 track (thumb-friendly on phones).
    <button role="switch" aria-checked={dark} aria-label="Dark mode" onClick={toggle} className="grid h-11 w-11 place-items-center">
      <span className={`relative h-6 w-11 rounded-full transition ${dark ? "bg-primary" : "bg-border"}`}>
        <span className={`absolute top-0.5 h-5 w-5 rounded-full bg-white shadow left-0.5 transition-transform duration-300 ease-out ${dark ? "translate-x-5" : ""}`} />
      </span>
    </button>
  );
}

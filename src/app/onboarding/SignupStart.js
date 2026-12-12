"use client";

import { useCallback, useEffect, useRef, useState } from "react";
import LeadMatch from "./LeadMatch";
import OnboardingChat from "./OnboardingChat";

// A workshop lead on this number → the one-tap "Is this your child?" screen; otherwise (or "another child") Loki's chat.
export default function SignupStart({ matches, accountId, ...chat }) {
  const [chatMode, setChatMode] = useState(!matches?.length);
  const [welcome, setWelcome] = useState(null);
  const leaving = useRef(false);
  const leave = useCallback((to) => {
    if (leaving.current) return;
    leaving.current = true;
    window.location.replace(to);
  }, []);

  function complete(name, to, teacher = false) {
    const key = "bt_welcome_seen:" + accountId;
    try {
      if (localStorage.getItem(key)) return leave(to);
      localStorage.setItem(key, "1");
    } catch {}
    setWelcome({ name: name.trim().split(/\s+/)[0], to, teacher });
  }
  useEffect(() => {
    if (!welcome) return;
    const reduced = window.matchMedia("(prefers-reduced-motion: reduce)").matches;
    const timer = setTimeout(() => leave(welcome.to), reduced ? 1000 : 2200);
    return () => clearTimeout(timer);
  }, [welcome, leave]);

  if (welcome) return (
    <button autoFocus type="button" className="bt-welcome fixed inset-0 z-50 grid w-full place-content-center justify-items-center gap-4 bg-primary-soft px-5 text-center" onClick={() => leave(welcome.to)}>
      <span aria-hidden="true" className="bt-welcome-mark relative grid size-24 place-items-center"><img src="/brand/mark.svg" width="56" height="56" alt="" /></span>
      <span className="text-sm text-muted">Entering the AI world</span>
      <strong className="text-2xl">Welcome, {welcome.name}. {welcome.teacher ? "Your teacher dashboard is ready." : "Module 0 is ready."}</strong>
      <span className="text-xs text-muted">Tap anywhere to continue</span>
    </button>
  );
  if (chatMode) return <OnboardingChat onComplete={complete} {...chat} />;
  return <LeadMatch onComplete={complete} matches={matches} paid={chat.paid} next={chat.next}
    onSomeoneElse={() => {
      fetch("/api/lead-match", { method: "POST", headers: { "content-type": "application/json" }, body: JSON.stringify({ action: "sibling" }) }).catch(() => {});
      setChatMode(true);
    }} />;
}

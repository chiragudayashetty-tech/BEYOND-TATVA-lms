"use client";

import { useState } from "react";
import LeadMatch from "./LeadMatch";
import OnboardingChat from "./OnboardingChat";

// A workshop lead on this number → the one-tap "Is this your child?" screen; otherwise (or "another child") Loki's chat.
export default function SignupStart({ matches, ...chat }) {
  const [chatMode, setChatMode] = useState(!matches?.length);
  if (chatMode) return <OnboardingChat {...chat} />;
  return <LeadMatch matches={matches} paid={chat.paid} next={chat.next}
    onSomeoneElse={() => {
      fetch("/api/lead-match", { method: "POST", headers: { "content-type": "application/json" }, body: JSON.stringify({ action: "sibling" }) }).catch(() => {});
      setChatMode(true);
    }} />;
}

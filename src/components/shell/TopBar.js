"use client";

import SignOutForm from "@/components/SignOutForm";
import { startNavLoader } from "@/components/TopLoader";
import Link from "next/link";
import { usePathname, useRouter } from "next/navigation";
import { useEffect, useRef, useState } from "react";
import { Bell, LogOut, Search, Settings, User } from "lucide-react";
import ThemeToggle from "@/components/ThemeToggle";
import { Avatar, toneClass, toneFill } from "@/components/ui";
import { studioSectionFor } from "@/lib/nav";

function useOutside(ref, close) {
  useEffect(() => {
    const h = (e) => !ref.current?.contains(e.target) && close();
    document.addEventListener("click", h);
    return () => document.removeEventListener("click", h);
  }, [ref, close]);
}

export default function TopBar({ name, role, greeting }) {
  const router = useRouter();
  const [q, setQ] = useState("");
  const [menu, setMenu] = useState(null);
  const ref = useRef(null);
  useOutside(ref, () => setMenu(null));
  const notifications = [];
  const unread = 0;
  const pathname = usePathname();
  // Studio: the current section's colour runs along the top and its name sits on the left (the only cue on a phone).
  const here = role === "admin" ? studioSectionFor(pathname) : null;

  return (
    <header className="sticky top-0 z-30 bg-bg/80 backdrop-blur-md">
      {here && <div aria-hidden className={`h-1 ${toneFill[here.tone] ?? toneFill.primary}`} />}
      <div className="flex items-center gap-3 px-4 py-3 sm:px-6 lg:px-8">
        <div className="min-w-0 flex-1 lg:flex-none">
          {here && !greeting && (
            <>
              <span className={`chip ${toneClass(here.tone)} text-[10px] font-semibold uppercase tracking-wider`}>{here.section ?? "Studio"}</span>
              <p className="mt-0.5 truncate font-display text-lg font-semibold leading-tight">{here.label}</p>
            </>
          )}
          {greeting && (
            <>
              <p className="text-xs text-muted">{greeting.top}</p>
              <p className="truncate font-display text-lg font-semibold leading-tight">{greeting.name}</p>
            </>
          )}
        </div>

        <form
          onSubmit={(e) => { e.preventDefault(); if (location.pathname !== "/search") startNavLoader(); router.push(`/search?q=${encodeURIComponent(q)}`); }}
          className="ml-auto hidden w-full max-w-sm items-center gap-2 rounded-full border border-border/70 bg-surface px-4 shadow-sm md:flex"
        >
          <Search className="h-4 w-4 text-subtle" />
          <input value={q} onChange={(e) => setQ(e.target.value)} placeholder="Search courses, lessons, topics" className="w-full bg-transparent py-2.5 text-sm outline-none placeholder:text-subtle" />
          <kbd className="hidden rounded-md border border-border px-1.5 text-[10px] text-subtle xl:block">/</kbd>
        </form>

        <div ref={ref} className="flex items-center gap-2">
          <Link href="/search" aria-label="Search" className="grid h-11 w-11 place-items-center rounded-2xl border border-border/70 bg-surface text-muted shadow-sm md:hidden"><Search className="h-[18px] w-[18px]" /></Link>
          <ThemeToggle />
          <div className="relative">
            <button onClick={() => setMenu(menu === "bell" ? null : "bell")} aria-label="Notifications"
              className="relative grid h-11 w-11 place-items-center rounded-2xl border border-border/70 bg-surface text-muted shadow-sm hover:text-fg">
              <Bell className="h-[18px] w-[18px]" />
              {unread > 0 && <span className="absolute -right-1 -top-1 grid h-4 min-w-4 place-items-center rounded-full bg-danger px-1 text-[10px] font-bold text-white">{unread}</span>}
            </button>
            {menu === "bell" && (
              <div className="absolute right-0 top-14 w-[min(20rem,calc(100vw-2rem))] animate-[pop_.15s_ease-out] rounded-2xl border border-border bg-surface p-2 shadow-xl">
                <div className="px-3 py-2 text-sm font-semibold">Notifications</div>
                {notifications.length === 0 && <div className="px-3 pb-3 text-sm text-muted">You&apos;re all caught up.</div>}
                {notifications.map((n) => (
                  <div key={n.title} className="flex gap-3 rounded-xl px-3 py-2.5 hover:bg-surface-2">
                    <span className={`mt-1.5 h-2 w-2 shrink-0 rounded-full ${n.unread ? "bg-primary" : "bg-transparent"}`} />
                    <div>
                      <div className="text-sm font-medium">{n.title}</div>
                      <div className="text-xs text-muted">{n.time}</div>
                    </div>
                  </div>
                ))}
              </div>
            )}
          </div>
          <div className="relative">
            <button onClick={() => setMenu(menu === "me" ? null : "me")} aria-label="Account" className="rounded-full ring-offset-2 ring-offset-bg focus-visible:ring-2 focus-visible:ring-primary">
              <Avatar name={name} size="h-11 w-11 text-sm" />
            </button>
            {menu === "me" && (
              <div className="absolute right-0 top-14 w-60 animate-[pop_.15s_ease-out] rounded-2xl border border-border bg-surface p-2 shadow-xl">
                <div className="px-3 py-2">
                  <div className="truncate font-semibold">{name}</div>
                  <div className="text-xs capitalize text-muted">{role}</div>
                </div>
                <Link href="/profile" className="flex items-center gap-3 rounded-xl px-3 py-3 text-sm hover:bg-surface-2"><User className="h-4 w-4 text-muted" /> Profile</Link>
                <Link href="/profile#settings" className="flex items-center gap-3 rounded-xl px-3 py-3 text-sm hover:bg-surface-2"><Settings className="h-4 w-4 text-muted" /> Settings</Link>
                <SignOutForm>
                  <button className="flex w-full items-center gap-3 rounded-xl px-3 py-3 text-sm text-danger hover:bg-danger-soft"><LogOut className="h-4 w-4" /> Log out</button>
                </SignOutForm>
              </div>
            )}
          </div>
        </div>
      </div>
    </header>
  );
}

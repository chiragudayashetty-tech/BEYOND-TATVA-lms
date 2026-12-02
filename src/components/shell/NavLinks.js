"use client";

import Link, { useLinkStatus } from "next/link";
import { usePathname } from "next/navigation";
import { useState } from "react";
import {
  Activity, BadgeCheck, BookOpen, CalendarCheck, CalendarDays, ChartLine, Circle, Clapperboard, ClipboardCheck, ClipboardList, Contact, Download, Flag, GraduationCap,
  House, KeyRound, LayoutDashboard, ListChecks, ReceiptText, School, User, UserCheck, Users, Workflow,
} from "lucide-react";

const Icons = {
  Activity, BadgeCheck, BookOpen, CalendarCheck, CalendarDays, ChartLine, Circle, Clapperboard, ClipboardCheck, ClipboardList, Contact, Download, Flag, GraduationCap,
  House, KeyRound, LayoutDashboard, ListChecks, ReceiptText, School, User, UserCheck, Users, Workflow,
};

// Lights up the tapped item straight away while its page loads (useLinkStatus must sit inside the Link).
function Pending() {
  const { pending } = useLinkStatus();
  return <span aria-hidden className={`pointer-events-none absolute inset-0 rounded-xl bg-primary/10 transition-opacity ${pending ? "opacity-100" : "opacity-0"}`} />;
}

// Studio pages are dynamic, so by default Next.js only prefetches them up to the loading skeleton.
// When the admin shows intent (hover, keyboard focus, touch), prefetch the whole page with its data,
// so the tap usually opens the finished page. Only on intent: prefetching every admin page on sight
// would run ~15 pages of queries on each visit.
function NavLink({ href, ...props }) {
  const [intent, setIntent] = useState(false);
  if (!href.startsWith("/admin")) return <Link href={href} {...props} />;
  const warm = () => setIntent(true);
  return <Link href={href} prefetch={intent ? true : null} onMouseEnter={warm} onFocus={warm} onTouchStart={warm} {...props} />;
}

// Studio links outside the sidebar (Studio home list, analytics tabs and tables): nothing is fetched just
// because the link is on screen; the whole page is prefetched once the admin shows intent.
export function StudioLink({ href, ...props }) {
  const [intent, setIntent] = useState(false);
  const warm = () => setIntent(true);
  return <Link href={href} prefetch={intent} onMouseEnter={warm} onFocus={warm} onTouchStart={warm} {...props} />;
}

const isActive = (pathname, href) => {
  const path = href.split("#")[0];
  if (href.includes("#")) return false;
  return pathname === path || (!["/browse", "/admin"].includes(path) && pathname.startsWith(`${path}/`)) || (path === "/course" && (pathname.startsWith("/watch/") || pathname === "/unlock"));
};

// Studio sidebar (dark): each section has its own colour (nav.js `tone`) for the dot, icons and active bar.
const studioTone = {
  overview: { dot: "bg-indigo-400", icon: "text-indigo-300", bar: "bg-indigo-400", active: "bg-indigo-400/15" },
  teach: { dot: "bg-violet-400", icon: "text-violet-300", bar: "bg-violet-400", active: "bg-violet-400/15" },
  people: { dot: "bg-emerald-400", icon: "text-emerald-300", bar: "bg-emerald-400", active: "bg-emerald-400/15" },
  grow: { dot: "bg-orange-400", icon: "text-orange-300", bar: "bg-orange-400", active: "bg-orange-400/15" },
};

export function SidebarLinks({ items, studio = false }) {
  const pathname = usePathname();
  return (
    <ul className="space-y-0.5">
      {items.map(({ href, label, icon, section, tone }, i) => {
        const Icon = Icons[icon] ?? Icons.Circle;
        const active = isActive(pathname, href);
        const header = section && section !== items[i - 1]?.section;
        if (studio) {
          const t = studioTone[tone] ?? studioTone.overview;
          return (
            <li key={href}>
              {header && (
                <div className="mx-3 mb-1.5 mt-5 flex items-center gap-2 text-[11px] font-semibold uppercase tracking-wider text-slate-400">
                  <span className={`h-1.5 w-1.5 rounded-full ${t.dot}`} />{section}
                </div>
              )}
              <NavLink href={href} aria-current={active ? "page" : undefined}
                className={`relative flex min-h-11 items-center gap-3 rounded-xl px-3 py-2.5 text-sm font-medium transition ${active ? `${t.active} text-white` : "text-slate-300 hover:bg-white/5 hover:text-white"}`}>
                {active && <span aria-hidden className={`bt-active-bar absolute inset-y-2 left-0 w-1 rounded-full ${t.bar}`} />}
                <Icon className={`h-[18px] w-[18px] ${t.icon}`} strokeWidth={active ? 2.25 : 1.75} />
                {label}
                <Pending />
              </NavLink>
            </li>
          );
        }
        return (
          <li key={href}>
            {header && <div className="mx-3 mb-1.5 mt-5 text-[11px] font-semibold uppercase tracking-wider text-subtle">{section}</div>}
            <NavLink href={href} aria-current={active ? "page" : undefined}
              className={`relative flex min-h-11 items-center gap-3 rounded-xl px-3 py-2.5 text-sm font-medium transition ${active ? "bg-primary-soft text-primary" : "text-muted hover:bg-surface-2 hover:text-fg"}`}>
              <Icon className="h-[18px] w-[18px]" strokeWidth={active ? 2.25 : 1.75} />
              {label}
              <Pending />
            </NavLink>
          </li>
        );
      })}
    </ul>
  );
}

// Active tab colour per Studio section (students and teachers have no tone: brand indigo).
const tabTone = { teach: "text-teach", people: "text-people", grow: "text-grow" };

export function MobileTabs({ items }) {
  const pathname = usePathname();
  return (
    <nav className="fixed inset-x-0 bottom-0 z-40 border-t border-border bg-surface/95 pb-[env(safe-area-inset-bottom)] backdrop-blur lg:hidden">
      <ul className="grid" style={{ gridTemplateColumns: `repeat(${items.length}, 1fr)` }}>
        {items.map(({ href, label, icon, tone }) => {
          const Icon = Icons[icon] ?? Icons.Circle;
          const active = isActive(pathname, href);
          return (
            <li key={href}>
              <NavLink href={href} aria-current={active ? "page" : undefined} className={`relative flex min-h-14 flex-col items-center justify-center gap-1 py-2 text-[11px] font-medium ${active ? (tabTone[tone] ?? "text-primary") : "text-subtle"}`}>
                <Icon className="h-5 w-5" strokeWidth={active ? 2.25 : 1.75} />
                {label}
                <Pending />
              </NavLink>
            </li>
          );
        })}
      </ul>
    </nav>
  );
}

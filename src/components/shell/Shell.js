import Link from "next/link";
import Logo from "@/components/Logo";
import { Avatar } from "@/components/ui";
import { isPreview, requireRole } from "@/lib/supabase/server";
import PreviewSwitcher from "./PreviewSwitcher";
import { nav } from "@/lib/nav";
import { MobileTabs, SidebarLinks } from "./NavLinks";
import TopBar from "./TopBar";

const greet = () => {
  const h = Number(new Date().toLocaleString("en-IN", { hour: "numeric", hour12: false, timeZone: "Asia/Kolkata" }));
  return h < 12 ? "Good morning" : h < 17 ? "Good afternoon" : "Good evening";
};

// App frame for every signed-in page. `roles` limits who may open the page (admins can open all).
export default async function Shell({ roles, children, greeting = false }) {
  const { profile, hasAccess } = await requireRole(roles);
  const items = nav[profile.role] ?? nav.student;

  const studio = profile.role === "admin";

  return (
    <div className="min-h-screen lg:pl-[16.5rem]">
      {studio ? (
        // Studio: a navy floating sidebar with colour-coded sections, so it never looks like the student app.
        <aside className="fixed inset-y-3 left-3 z-40 hidden w-60 flex-col rounded-3xl bg-[#0f172a] text-slate-200 shadow-[0_12px_40px_-16px_rgb(15_23_42/0.6)] ring-1 ring-white/5 lg:flex">
          <div className="px-5 pb-3 pt-5">
            <Logo href="/admin" onDark />
            <span className="mt-1 inline-block rounded-md bg-white/10 px-1.5 py-0.5 text-[10px] font-bold uppercase tracking-wider text-indigo-200">Studio</span>
          </div>
          <nav className="flex-1 overflow-y-auto px-3 pb-4">
            <SidebarLinks items={items.main} studio />
            <div className="mx-3 mb-2 mt-6 text-[11px] font-semibold uppercase tracking-wider text-slate-400">Preview as</div>
            <SidebarLinks items={items.more} studio />
          </nav>
          <Link href="/profile" className="m-3 flex items-center gap-3 rounded-2xl bg-white/5 p-3 transition hover:bg-white/10">
            <Avatar name={profile.full_name} />
            <div className="min-w-0">
              <div className="truncate text-sm font-semibold text-white">{profile.full_name}</div>
              <div className="text-xs text-slate-400">View profile</div>
            </div>
          </Link>
        </aside>
      ) : (
        <aside className="fixed inset-y-3 left-3 z-40 hidden w-60 flex-col rounded-3xl border border-border/70 bg-surface shadow-[0_12px_40px_-20px_rgb(79_70_229/0.3)] lg:flex">
          <div className="px-5 py-5"><Logo href="/dashboard" /></div>
          <nav className="flex-1 overflow-y-auto px-3 pb-4">
            <SidebarLinks items={items.main} />
            {items.more.length > 0 && (
              <>
                <div className="mx-3 mb-2 mt-6 text-[11px] font-semibold uppercase tracking-wider text-subtle">You</div>
                <SidebarLinks items={items.more} />
              </>
            )}
          </nav>
          <Link href="/profile" className="m-3 flex items-center gap-3 rounded-2xl bg-surface-2 p-3 transition hover:bg-primary-soft">
            <Avatar name={profile.full_name} />
            <div className="min-w-0">
              <div className="truncate text-sm font-semibold">{profile.full_name}</div>
              <div className="text-xs text-muted">View profile</div>
            </div>
          </Link>
        </aside>
      )}

      <TopBar
        name={profile.full_name}
        role={profile.role}
        greeting={greeting ? { top: `${greet()},`, name: profile.full_name } : null}
      />
      <main className="bt-page mx-auto w-full max-w-7xl px-4 pb-32 pt-6 sm:px-6 lg:px-8 lg:pb-12">{children}</main>
      <MobileTabs items={items.mobile} />
      {isPreview && <PreviewSwitcher role={profile.role} hasAccess={hasAccess} />}
    </div>
  );
}

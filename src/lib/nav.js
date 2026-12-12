// Navigation per role. Icons are lucide-react component names, resolved in the shell.

export const nav = {
  student: {
    main: [
      { href: "/browse", label: "Dashboard", icon: "LayoutDashboard" },
      { href: "/course", label: "Course", icon: "BookOpen" },
      { href: "/activities", label: "Study Kit", icon: "ClipboardList" },
      { href: "/downloads", label: "Downloads", icon: "Download" },
      { href: "/progress", label: "Progress", icon: "ChartLine" },
      { href: "/certificates", label: "Certificate", icon: "BadgeCheck" },
    ],
    more: [],
    mobile: [
      { href: "/browse", label: "Home", icon: "House" },
      { href: "/course", label: "Course", icon: "BookOpen" },
      { href: "/activities", label: "Study Kit", icon: "ClipboardList" },
      { href: "/progress", label: "Progress", icon: "ChartLine" },
      { href: "/profile", label: "Profile", icon: "User" },
    ],
  },
  teacher: {
    main: [
      { href: "/teacher", label: "My Class", icon: "Users" },
      { href: "/course", label: "Course", icon: "BookOpen" },
    ],
    more: [],
    mobile: [
      { href: "/teacher", label: "Class", icon: "Users" },
      { href: "/course", label: "Course", icon: "BookOpen" },
      { href: "/profile", label: "Profile", icon: "User" },
    ],
  },
  // Studio: only accounts on the studio_admins allowlist ever get this role.
  admin: {
    // Studio is colour-coded: every link has a `section` and a `tone` (its section's colour). The sidebar starts a
    // headed list whenever `section` changes; the top bar shows the current section in its colour.
    main: [
      { href: "/admin/today", label: "Today", icon: "CalendarCheck", tone: "overview" },
      { href: "/admin", label: "Studio home", icon: "LayoutDashboard", tone: "overview" },
      { href: "/admin/content", label: "Content", icon: "Clapperboard", section: "Teach", tone: "teach" },
      { href: "/admin/quizzes", label: "Quizzes", icon: "ListChecks", section: "Teach", tone: "teach" },
      { href: "/admin/assignments", label: "Assignments", icon: "ClipboardCheck", section: "Teach", tone: "teach" },
      { href: "/admin/enrollments", label: "Payments", icon: "UserCheck", section: "Students and payments", tone: "people" },
      { href: "/admin/people", label: "Schools & people", icon: "Users", section: "Students and payments", tone: "people" },
      { href: "/admin/access", label: "School keys", icon: "KeyRound", section: "Students and payments", tone: "people" },
      { href: "/admin/races", label: "Races and batches", icon: "Flag", section: "Students and payments", tone: "people" },
      { href: "/admin/pipeline", label: "Pipeline", icon: "Contact", section: "Grow", tone: "grow" },
      { href: "/admin/outreach", label: "School outreach", icon: "School", section: "Grow", tone: "grow" },
      { href: "/admin/analytics", label: "Analytics", icon: "ChartLine", section: "Grow", tone: "grow" },
      { href: "/admin/analytics/live", label: "Live tracking", icon: "Activity", section: "Grow", tone: "grow" },
      { href: "/admin/automations", label: "WhatsApp", icon: "Workflow", section: "Grow", tone: "grow" },
    ],
    more: [
      { href: "/browse", label: "Student view", icon: "GraduationCap" },
      { href: "/course", label: "Course page", icon: "BookOpen" },
    ],
    mobile: [
      { href: "/admin/today", label: "Today", icon: "CalendarCheck", tone: "overview" },
      { href: "/admin", label: "Studio", icon: "LayoutDashboard", tone: "overview" },
      { href: "/admin/assignments", label: "Review", icon: "ClipboardCheck", tone: "teach" },
      { href: "/admin/enrollments", label: "Enrolled", icon: "UserCheck", tone: "people" },
      { href: "/profile", label: "Profile", icon: "User" },
    ],
  },
};

// The Studio link (with its section and tone) a path belongs to: the longest matching href wins, so
// /admin/analytics/live is "Live tracking" and /admin/quizzes/123 is "Quizzes". Other /admin pages
// (e.g. Reconciliation, not in the sidebar) fall back to plain "Studio".
export function studioSectionFor(pathname = "") {
  let best = null;
  for (const item of nav.admin.main) {
    const hit = pathname === item.href || (item.href !== "/admin" && pathname.startsWith(`${item.href}/`));
    if (hit && (!best || item.href.length > best.href.length)) best = item;
  }
  if (!best && pathname.startsWith("/admin")) return { href: pathname, label: "Studio", tone: "overview" };
  return best;
}

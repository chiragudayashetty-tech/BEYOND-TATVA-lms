import { createServerClient } from "@supabase/ssr";
import { SUPABASE_KEY, SUPABASE_URL } from "./config";
import { cookies } from "next/headers";
import { cache } from "react";
import { safeNext } from "../safe-next";

// Supabase client for Server Components, Route Handlers and Server Actions.
export async function createClient() {
  const cookieStore = await cookies();
  return createServerClient(SUPABASE_URL, SUPABASE_KEY, {
    cookies: {
      getAll: () => cookieStore.getAll(),
      setAll(cookiesToSet) {
        try {
          cookiesToSet.forEach(({ name, value, options }) => cookieStore.set(name, value, options));
        } catch {
          // Called from a Server Component; proxy.js refreshes the session instead.
        }
      },
    },
  });
}

// The signed-in user and their profile (null profile = not onboarded yet). Cached per request.
// Local design preview only: DEV_PREVIEW_ROLE=student|parent|teacher|admin fakes a signed-in user in `next dev`.
const PREVIEW = process.env.NODE_ENV === "development" ? process.env.DEV_PREVIEW_ROLE : undefined;

export const getSession = cache(async () => {
  if (PREVIEW) {
    const picked = (await cookies()).get("preview_role")?.value;
    const role = ["student", "teacher", "admin"].includes(picked) ? picked : PREVIEW;
    const unlocked = (await cookies()).get("preview_access")?.value === "1";
    return { ...previewSession(role), hasAccess: role !== "student" || unlocked };
  }
  return realSession();
});

export const isPreview = Boolean(PREVIEW);

const previewNames = { student: "Ananya Rao", teacher: "Meera D'Souza", admin: "Chirag Shetty" };

function previewSession(role) {
  return {
    user: { id: "preview", email: "preview@example.com" },
    profile: { id: "preview", role, full_name: previewNames[role], grade: role === "student" ? 9 : null, guardian_consent_at: null, teacher_terms_at: "2026-11-02", teacher_revoked_at: null },
  };
}

const PROFILE_FIELDS = "id, role, full_name, avatar, grade, guardian_consent_at, school_id, guardian_phone, teacher_terms_at, teacher_revoked_at";

// The signed-in user from the verified session token: no network call to Supabase Auth.
async function currentUser(supabase) {
  const { data } = await supabase.auth.getClaims();
  const c = data?.claims;
  if (!c?.sub) return null;
  return { id: c.sub, email: c.email ?? null, phone: c.phone || null, user_metadata: c.user_metadata ?? {}, app_metadata: c.app_metadata ?? {}, aal: c.aal ?? null };
}

async function realSession() {
  const supabase = await createClient();
  const user = await currentUser(supabase);
  if (!user) return { user: null, profile: null };
  const loadProfile = () => supabase.from("profiles").select(PROFILE_FIELDS).eq("id", user.id).maybeSingle();
  // Profile and access in parallel: one database round trip instead of two.
  let [{ data: profile }, { data: access }] = await Promise.all([
    loadProfile(),
    supabase.from("course_access").select("course_id").eq("student_id", user.id).maybeSingle(),
  ]);

  // First sign-in of an email on the Studio allowlist: becomes admin, skipping student onboarding.
  if (!profile) {
    const { data: madeAdmin } = await supabase.rpc("claim_studio_admin");
    if (madeAdmin) ({ data: profile } = await loadProfile());
  }

  // Teachers and admins can watch everything (has_course_access in the database); parents only follow progress.
  let hasAccess = Boolean(profile && (profile.role === "teacher" || profile.role === "admin"));
  if (profile?.role === "student") {
    // Website purchases are claimed at sign-in (auth/callback), after onboarding and on /unlock,
    // not on every page: that extra database call slowed every tap for free students.
    hasAccess = Boolean(access);
  }
  return { user, profile, hasAccess };
}

// Studio's real admin check: the database's is_admin() (email still on the Studio list and confirmed),
// not only the "admin" label on the profile, which stays when someone is taken off the list. Cached per request.
const isStudioAdmin = cache(async () => {
  if (PREVIEW) return true;
  const supabase = await createClient();
  const { data } = await supabase.rpc("is_admin");
  return data === true;
});

// For pages that belong to some roles only. Admins can open everything.
// Studio pages (roles = ["admin"]) also need is_admin(); it runs side by side with the session load.
export async function requireRole(roles) {
  const { redirect, notFound } = await import("next/navigation");
  const studioOnly = roles.length === 1 && roles[0] === "admin";
  const [session, studioOk] = await Promise.all([getSession(), studioOnly ? isStudioAdmin() : true]);
  if (!session.user) redirect("/login");
  if (!session.profile) {
    // Come back to the page they asked for (e.g. /unlock or a lesson) once their account is set up.
    const { headers } = await import("next/headers");
    const path = (await headers()).get("x-pathname");
    const back = safeNext(path, null);
    redirect(back ? `/onboarding?next=${encodeURIComponent(back)}` : "/onboarding");
  }
  if (!roles.includes(session.profile.role) && session.profile.role !== "admin") redirect(homeFor(session.profile.role));
  // Labelled admin but no longer on the Studio list: no Studio (and no redirect loop back to /admin).
  if (studioOnly && !studioOk) notFound();
  // Two-step login for Studio admins: off until REQUIRE_ADMIN_MFA=1 (postponed 2026-11-14, see docs/PROJECT.md).
  if (process.env.REQUIRE_ADMIN_MFA === "1" && session.profile.role === "admin" && session.user.id !== "preview" && session.user.aal !== "aal2") {
    const { headers } = await import("next/headers");
    const back = safeNext((await headers()).get("x-pathname"), "/admin");
    redirect(`/mfa?next=${encodeURIComponent(back)}`);
  }
  return session;
}

// First line of every Studio page: the caller must be a Studio admin before any data is read.
// Returns the session and its Supabase client (reads still go through RLS as that admin).
export async function requireAdmin() {
  const session = await requireRole(["admin"]);
  return { ...session, supabase: await createClient() };
}

// Studio pages whose reads are all RLS-protected: run the admin check and the reads side by side, so the
// check adds no extra round trip. A non-admin is redirected before anything renders. Pages that use the
// service role or call an outside service must `await requireAdmin()` first instead.
export async function adminPage(load) {
  const supabase = await createClient();
  const [session, data] = await Promise.all([requireAdmin(), load(supabase)]);
  return { ...session, ...data };
}

// Server actions are public endpoints (anyone can POST to them), so every Studio action asks this first.
// Returns the caller's Supabase client when they are a Studio admin, else null.
export async function studioClient() {
  if (PREVIEW) return null; // local preview has no real session: nothing can be saved
  const supabase = await createClient();
  const { data } = await supabase.rpc("is_admin");
  return data === true ? supabase : null;
}

export const homeFor = (role) => ({ student: "/browse", teacher: "/teacher", admin: "/admin" })[role] ?? "/onboarding";

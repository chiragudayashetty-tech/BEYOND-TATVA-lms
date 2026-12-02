import { cache } from "react";
import { unstable_cache } from "next/cache";
import { createClient as createAnonClient } from "@supabase/supabase-js";
import { createClient, getSession } from "./supabase/server";
import { SUPABASE_KEY, SUPABASE_URL } from "./supabase/config";
import { COURSE_ID, buildCourse } from "./catalog";
import { signBunnyEmbed } from "./bunny";

const CATALOG = {
  course: "id, title, tagline, description, grade, hero_url, price_inr, list_price_inr, batch1_start",
  chapters: "id, title, blurb, position, release_at, is_free, thumbnail_url, batch_week, batch1_week",
  lessons: "id, chapter_id, title, description, position, minutes",
};

async function loadCatalog(supabase, courseId) {
  const [{ data: course }, { data: chapters }, { data: lessons }] = await Promise.all([
    supabase.from("courses").select(CATALOG.course).eq("id", courseId).single(),
    supabase.from("chapters").select(CATALOG.chapters).eq("course_id", courseId),
    supabase.from("lessons").select(CATALOG.lessons).eq("course_id", courseId),
  ]);
  return { course, chapters: chapters ?? [], lessons: lessons ?? [] };
}

// Published course content is the same for every student, so it is cached across requests (no cookies:
// anonymous client, published rows only). Studio saves call updateTag(COURSE_TAG) to refresh it.
export const COURSE_TAG = "course";
const cachedCatalog = unstable_cache(
  async (courseId) => {
    const catalog = await loadCatalog(createAnonClient(SUPABASE_URL, SUPABASE_KEY, { auth: { persistSession: false } }), courseId);
    if (!catalog.course) throw new Error("course not found"); // never cache a failed read
    return catalog;
  },
  ["course-catalog-v1"],
  { tags: [COURSE_TAG], revalidate: 300 },
);

// The course with the viewer's progress. Lesson titles are public; videos are fetched separately.
// Admins read live (they also see unpublished drafts); everyone else gets the cached copy.
export const getCourse = cache(async (courseId = COURSE_ID) => {
  const supabase = await createClient();
  const { user, profile } = await getSession();
  const live = user?.id === "preview" || profile?.role === "admin";
  const progress = user && user.id !== "preview"
    ? supabase.from("lesson_progress").select("lesson_id, seconds_watched, last_position_seconds, completed_at, updated_at, watched_pct, video_seconds").eq("student_id", user.id)
    : Promise.resolve({ data: [] });
  const catalogP = live ? loadCatalog(supabase, courseId) : cachedCatalog(courseId).catch(() => loadCatalog(supabase, courseId));
  // Weekly batches: each student's own module dates (their batch decides when a module opens).
  const releases = user && user.id !== "preview" && !live
    ? supabase.rpc("my_module_releases", { p_course: courseId })
    : Promise.resolve({ data: [] });
  const [{ course, chapters: baseChapters, lessons }, { data: rows }, { data: mine }] = await Promise.all([catalogP, progress, releases]);
  const ownDate = new Map((mine ?? []).map((r) => [r.chapter_id, r.release_at]));
  const chapters = baseChapters.map((ch) => (ownDate.has(ch.id) ? { ...ch, release_at: ownDate.get(ch.id) } : ch));
  const progressRows = rows ?? [];
  const done = new Set(progressRows.filter((r) => r.completed_at).map((r) => r.lesson_id));
  return buildCourse(course, chapters, lessons, done, progressRows);
});

// Studio: the live catalog (drafts included) without anyone's progress. Doesn't wait for the session, so a
// Studio page can load it side by side with its other reads. RLS shows drafts to admins only.
export const getStudioCourse = cache(async (courseId = COURSE_ID) => {
  const { course, chapters, lessons } = await loadCatalog(await createClient(), courseId);
  return buildCourse(course, chapters, lessons, new Set(), []);
});

// The video link for a lesson, or null when the viewer may not watch it (enforced by RLS).
export async function getLessonVideo(lessonId) {
  const supabase = await createClient();
  const { data } = await supabase.from("lesson_media").select("video_url").eq("lesson_id", lessonId).maybeSingle();
  // Bunny links are signed per view (BUNNY_EMBED_TOKEN_KEY); unchanged when the key isn't set.
  return data?.video_url ? signBunnyEmbed(data.video_url, { key: process.env.BUNNY_EMBED_TOKEN_KEY }) : null;
}

// Dashboard stats from my_learning_stats() (migration 10): AI points with breakdown, lessons, quizzes, assignments, quick checks.
// Preview (no real student) gets a fixed sample so the screens can be built and tested.
const PREVIEW_STATS = {
  xp: 340, xp_breakdown: { checks: 60, quizzes: 80, modules: 100, assignments: 100, total: 340 }, minutes_total: 95,
  lessons_done: 7, quizzes_passed: 1, assignments_graded: 3, checks_answered: 14, checks_correct: 12,
};
const PREVIEW_BOARD = {
  top: [["Asha R.", 520], ["Ravi K.", 410], ["You", 340], ["Meera S.", 300], ["Kiran P.", 260]].map(([name, xp], i) => ({ rank: i + 1, name, xp, me: name === "You" })),
  me: { rank: 3, xp: 340, hidden: false }, players: 5,
};
export const getLearningStats = cache(async () => {
  const { user } = await getSession();
  if (!user) return null;
  if (user.id === "preview") return PREVIEW_STATS;
  const supabase = await createClient();
  const { data, error } = await supabase.rpc("my_learning_stats");
  return error ? null : data;
});

// AI points leaderboard: { scope, batch, top: [{ rank, name: "Asha R.", xp, me }], me: { rank, xp, hidden } | null, players }.
// scope "batch" = only the viewer's weekly batch (batch is null when they have none); "all" = every student.
export const getLeaderboard = cache(async (limit = 10, scope = "all") => {
  const { user } = await getSession();
  if (!user) return null;
  if (user.id === "preview") return PREVIEW_BOARD;
  const supabase = await createClient();
  let { data, error } = await supabase.rpc("xp_leaderboard", { p_limit: limit, p_scope: scope });
  // Until migration 20261116000004 (live as 20261116000003_leaderboard_visible_and_batches) is live there is no scope: fall back to the whole list.
  if (error) ({ data, error } = await supabase.rpc("xp_leaderboard", { p_limit: limit }));
  return error ? null : data;
});

// Owner analytics for Studio (admins only, migration 10). Returns null on error or for non-admins.
export async function getInsights(days = 30) {
  const { data, error } = await (await createClient()).rpc("admin_insights", { p_days: days });
  return error ? null : data;
}

// Module attachments (migration 11), grouped by chapter id. RLS returns only modules open to the viewer
// (admins: all). Each file gets short-lived signed links: one to view, one that downloads.
export const getModuleResources = cache(async () => {
  const { user } = await getSession();
  if (!user || user.id === "preview") return {};
  const supabase = await createClient();
  const { data: rows } = await supabase.from("module_resources").select("id, chapter_id, title, file_path, mime, size_bytes, position, created_at").order("position").order("created_at");
  if (!rows?.length) return {};
  const paths = rows.map((r) => r.file_path);
  const bucket = supabase.storage.from("module-resources");
  const [{ data: views }, { data: downloads }] = await Promise.all([bucket.createSignedUrls(paths, 3600), bucket.createSignedUrls(paths, 3600, { download: true })]);
  const view = Object.fromEntries((views ?? []).map((v) => [v.path, v.signedUrl]));
  const down = Object.fromEntries((downloads ?? []).map((v) => [v.path, v.signedUrl]));
  const out = {};
  for (const r of rows) (out[r.chapter_id] ??= []).push({ ...r, view: view[r.file_path] ?? null, download: down[r.file_path] ?? null });
  return out;
});

// Monthly newsletters (migration 20261106000001), newest first, with signed view/download links.
// RLS returns them only to enrolled students, teachers and admins.
export const getNewsletters = cache(async () => {
  const { user } = await getSession();
  if (!user || user.id === "preview") return [];
  const supabase = await createClient();
  const { data: rows } = await supabase.from("newsletters").select("id, title, issue_date, file_path, mime, size_bytes").order("issue_date", { ascending: false });
  if (!rows?.length) return [];
  const paths = rows.map((r) => r.file_path);
  const bucket = supabase.storage.from("newsletters");
  const [{ data: views }, { data: downloads }] = await Promise.all([bucket.createSignedUrls(paths, 3600), bucket.createSignedUrls(paths, 3600, { download: true })]);
  const view = Object.fromEntries((views ?? []).map((v) => [v.path, v.signedUrl]));
  const down = Object.fromEntries((downloads ?? []).map((v) => [v.path, v.signedUrl]));
  return rows.map((r) => ({ ...r, view: view[r.file_path] ?? null, download: down[r.file_path] ?? null }));
});

// Quizzes and assignments the viewer can open, with their own results. RLS hides unpublished
// and locked ones, so this only ever returns what the student may see.
export const getActivities = cache(async () => {
  const { user } = await getSession();
  if (!user || user.id === "preview") return { quizzes: [], assignments: [], best: {}, submissions: {} };
  const supabase = await createClient();
  const [{ data: quizzes }, { data: assignments }, { data: attempts }, { data: subs }] = await Promise.all([
    supabase.from("quizzes").select("id, chapter_id, title, pass_percent, xp"),
    supabase.from("assignments").select("id, chapter_id, title, instructions, allow_text, allow_link, allow_files, max_marks, due_at, position").order("position").order("created_at"),
    supabase.from("quiz_attempts").select("quiz_id, score, total, passed").eq("student_id", user.id),
    supabase.from("assignment_submissions").select("id, assignment_id, status, marks, feedback, text_answer, link_url, files, updated_at").eq("student_id", user.id),
  ]);
  const best = {};
  for (const a of attempts ?? []) {
    const b = best[a.quiz_id];
    // tries: how many of the 2 allowed tries are used (see QUIZ_TRIES in lib/catalog.js).
    if (!b || a.score > b.score) best[a.quiz_id] = { score: a.score, total: a.total, passed: a.passed || Boolean(b?.passed), tries: (b?.tries ?? 0) + 1 };
    else { b.tries += 1; if (a.passed) b.passed = true; }
  }
  return {
    quizzes: quizzes ?? [],
    assignments: assignments ?? [],
    best,
    submissions: Object.fromEntries((subs ?? []).map((s) => [s.assignment_id, s])),
  };
});

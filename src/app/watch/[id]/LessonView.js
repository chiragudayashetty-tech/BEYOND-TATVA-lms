"use client";

import Link from "next/link";
import { useRouter } from "next/navigation";
import { useCallback, useEffect, useRef, useState } from "react";
import { ArrowLeft, ArrowRight, CalendarClock, CircleCheck, ClipboardList, Lock, PlayCircle, Sparkles, Zap } from "lucide-react";
import VideoPlayer from "@/components/VideoPlayer";
import OfflineDownload from "@/components/OfflineDownload";
import { Avatar, Badge, RichText } from "@/components/ui";
import { quizBadge, submissionBadge } from "@/components/activity";
import { canWatch, isComingSoon, isReleased, quizOpen } from "@/lib/catalog";
import { parseVideo, tracksProgress } from "@/lib/video";
import { createClient } from "@/lib/supabase/client";
import { localVideoUrl, useOffline } from "@/lib/offline";
import { trackSeen } from "@/lib/watch";
import { track } from "@/lib/track-client";

const tabs = ["Overview", "Notes"];
export default function LessonView({ course, lesson, hasAccess, video, activities, canSave, userId, adminPreview }) {
  const [tab, setTab] = useState("Overview");
  const [xp, setXp] = useState(0);
  const [done, setDone] = useState(lesson.done);
  const [saveError, setSaveError] = useState("");
  const [watchedPct, setWatchedPct] = useState(lesson.progressPct ?? (lesson.secondsWatched > 0 ? null : 0));
  const [watchSeconds, setWatchSeconds] = useState(lesson.secondsWatched ?? 0);
  const [startAt, setStartAt] = useState(() => lesson.lastPositionSeconds > 10 && lesson.durationSeconds > 0 && lesson.lastPositionSeconds < lesson.durationSeconds * 0.95
    ? lesson.lastPositionSeconds : 0);
  // seen/unsent: 10-second parts really played (src/lib/watch.js); unsent ones go with the next save.
  const playerRef = useRef({ max: lesson.secondsWatched ?? 0, position: startAt, duration: lesson.durationSeconds || lesson.mins * 60, track: { last: null, seen: new Set() }, unsent: new Set() });

  const resumeNote = startAt > 0 ? `Resumed from ${Math.floor(startAt / 60)}:${String(startAt % 60).padStart(2, "0")}` : "";
  // Visited pages are kept in the browser for 30 s (next.config.mjs). When this lesson becomes complete,
  // refresh so the dashboard and progress show it right away instead of a cached copy. Not on every
  // 15 s heartbeat: that would re-render the page for nothing.
  const router = useRouter();
  const wasDone = useRef(lesson.done);
  // Analytics props: new modules and lessons show up in Studio → Live tracking by themselves (grouped by these).
  const lessonProps = useCallback(() => {
    const m = course.modules.find((x) => x.n === lesson.module);
    return { course_id: course.id, module: lesson.module, module_title: m?.title ?? null, lesson_id: lesson.id, lesson_n: lesson.n, lesson_title: lesson.title, has_access: Boolean(hasAccess) };
  }, [course, lesson, hasAccess]);
  useEffect(() => {
    if (canSave) track("lesson_viewed", lessonProps());
  }, [canSave, lessonProps]);
  const refreshDone = useCallback(async () => {
    if (!canSave || !userId) return;
    const { data } = await createClient().from("lesson_progress").select("completed_at").eq("student_id", userId).eq("lesson_id", lesson.id).maybeSingle();
    const nowDone = Boolean(data?.completed_at);
    setDone(nowDone);
    if (nowDone && !wasDone.current) {
      track("lesson_completed", lessonProps());
      router.refresh();
    }
    wasDone.current = nowDone;
  }, [canSave, userId, lesson.id, router, lessonProps]);

  // Progress and answers go through checked database functions (save_progress / save_answer):
  // the database confirms the lesson is open for this student and caps watch time.
  const saveProgress = useCallback(async ({ seconds, position, duration, seen } = {}) => {
    if (!canSave || !userId) return { error: null };
    const { data, error } = await createClient().rpc("save_progress", {
      p_lesson: lesson.id,
      p_seconds: seconds ?? null,
      p_position: position ?? null,
      p_duration: duration ?? null,
      p_seen: seen ?? [],
    });
    if (!error) {
      if (typeof data === "number") setWatchedPct((pct) => Math.max(pct ?? 0, data));
      await refreshDone();
    }
    return { error };
  }, [canSave, userId, lesson.id, refreshDone]);

  const saveLatest = useCallback(async () => {
    const w = playerRef.current;
    if (!w.max && !w.position) return;
    setSaveError("");
    const seen = [...w.unsent];
    const { error } = await saveProgress({ seconds: Math.floor(w.max), position: Math.floor(w.position), duration: Math.floor(w.duration) || null, seen });
    if (!error) seen.forEach((p) => w.unsent.delete(p));
    if (error) setSaveError("Couldn't save your progress. Check your connection and try again.");
  }, [saveProgress]);

  // A heartbeat saves measured position every 15 seconds. Pause and page exit save immediately.
  useEffect(() => {
    const timer = setInterval(saveLatest, 15_000);
    const onHide = () => { if (document.visibilityState === "hidden") void saveLatest(); };
    window.addEventListener("pagehide", saveLatest);
    document.addEventListener("visibilitychange", onHide);
    return () => { clearInterval(timer); window.removeEventListener("pagehide", saveLatest); document.removeEventListener("visibilitychange", onHide); };
  }, [saveLatest]);

  const onProgress = useCallback((seconds, duration) => {
    const w = playerRef.current;
    w.max = Math.max(w.max, Math.floor(seconds));
    setWatchSeconds(w.max);
    w.position = Math.floor(seconds);
    w.duration = Math.floor(duration);
    trackSeen(w.track, seconds).forEach((p) => w.unsent.add(p));
    // The % shown comes back from the database on each save (parts really played, not the furthest point).
  }, []);
  const onPauseProgress = useCallback((seconds, duration) => {
    onProgress(seconds, duration);
    void saveLatest();
  }, [onProgress, saveLatest]);
  // A lesson already saved on this device plays from the saved copy: no data used, no buffering.
  const offlineCopy = useOffline()[lesson.id];
  const savedHere = offlineCopy?.status === "done" && offlineCopy.userId === userId;
  const [localSrc, setLocalSrc] = useState(null);
  useEffect(() => {
    if (!savedHere) return;
    let url = null; let gone = false;
    localVideoUrl(lesson.id).then((u) => { if (gone) { if (u) URL.revokeObjectURL(u); return; } url = u; setLocalSrc(u); });
    return () => { gone = true; if (url) URL.revokeObjectURL(url); setLocalSrc(null); };
  }, [savedHere, lesson.id]);
  const playSrc = (savedHere && localSrc) || video;
  const autoTracked = tracksProgress(parseVideo(playSrc));

  async function saveAnswer(question, correct) {
    if (correct) setXp((x) => x + 10);
    if (!canSave || !userId) return;
    const { error } = await createClient().rpc("save_answer", { p_lesson: lesson.id, p_question: question, p_correct: correct });
    if (!error) router.refresh(); // AI points and leaderboard
  }
  const noteKey = `notes:${lesson.id}`;
  // The Notes tab is never server-rendered (Overview opens first), so reading storage here is safe.
  const [notes, setNotes] = useState(() => {
    try { return typeof window === "undefined" ? "" : localStorage.getItem(noteKey) ?? ""; } catch { return ""; }
  });
  const [saved, setSaved] = useState(true);

  useEffect(() => {
    if (saved) return;
    const id = setTimeout(() => { try { localStorage.setItem(noteKey, notes); } catch {} setSaved(true); }, 600);
    return () => clearTimeout(id);
  }, [notes, saved, noteKey]);

  const index = course.lessons.findIndex((l) => l.id === lesson.id);
  const prev = course.lessons[index - 1];
  const mod = course.modules.find((m) => m.n === lesson.module);
  const moduleQuizzes = activities.quizzes.filter((quiz) => quiz.chapter_id === mod?.id);
  const moduleAssignments = activities.assignments.filter((assignment) => assignment.chapter_id === mod?.id);
  const nextRaw = course.lessons[index + 1];
  const next = nextRaw && (adminPreview || canWatch(course.modules.find((m) => m.n === nextRaw.module), hasAccess)) ? nextRaw : null;
  // What comes after this video: the next lesson, else this module's quiz or assignment, else back to the course.
  const quizDue = moduleQuizzes.find((quiz) => quizOpen(activities.best[quiz.id]));
  const assignmentDue = moduleAssignments.find((a) => !activities.submissions[a.id] || activities.submissions[a.id].status === "returned");
  const lastInModule = !next || next.module !== lesson.module;
  const after = lastInModule && quizDue ? { href: `/quiz/${quizDue.id}`, label: "Take the quiz", text: "Now check what you learned in the module quiz." }
    : lastInModule && assignmentDue ? { href: `/assignments/${assignmentDue.id}`, label: "Do the assignment", text: "Now try the assignment for this module." }
    : next ? { href: `/watch/${course.id}?lesson=${encodeURIComponent(next.id)}`, label: "Next lesson", text: `Up next: ${next.title}` }
    : nextRaw && !hasAccess ? { href: "/unlock", label: "Unlock the next module", text: "You finished the free module. Unlock the rest to keep going." }
    : { href: "/course", label: "Back to the course", text: "You're all caught up." };

  return (
    <div className="grid gap-6 xl:grid-cols-[1fr_340px]">
      <div className="min-w-0">
        <Link href="/course" className="btn-ghost -ml-3 mb-3"><ArrowLeft className="h-4 w-4" /> {course.title}</Link>
        <VideoPlayer src={playSrc} title={lesson.title} onAnswer={saveAnswer} onProgress={onProgress} onPauseProgress={onPauseProgress} startAt={startAt} />
        {resumeNote && <div className="mt-2 flex items-center justify-between gap-3 text-xs text-muted"><span>{resumeNote}</span><button type="button" className="min-h-11 px-2 font-medium text-primary underline" onClick={() => { playerRef.current.position = 0; setStartAt(-1); }}>Start over</button></div>}

        {video && mod && canWatch(mod, hasAccess) && (savedHere && localSrc
          ? <p className="mt-2 text-xs text-muted">Playing the copy saved on this device. No internet data is used.</p>
          : <OfflineDownload userId={userId} lessons={[{ id: lesson.id, n: lesson.n, title: lesson.title, mins: lesson.mins, courseId: course.id, module: mod.n, moduleTitle: mod.title }]} />)}

        {done && <div role="status" className="mt-4 flex flex-col gap-3 rounded-2xl border border-success/40 bg-success-soft p-4 sm:flex-row sm:items-center">
          <CircleCheck className="h-6 w-6 shrink-0 text-success" />
          <div className="min-w-0 flex-1">
            <div className="font-semibold">Lesson complete. Nice work!</div>
            <div className="text-sm text-muted">{after.text}</div>
          </div>
          <Link href={after.href} className="btn-primary w-full justify-center sm:w-auto">{after.label} <ArrowRight className="h-4 w-4" /></Link>
        </div>}

        {(moduleQuizzes.length > 0 || moduleAssignments.length > 0) && <section className="mt-5 rounded-2xl border border-border bg-surface p-4 sm:p-5" aria-labelledby="lesson-tasks-title">
          <h2 id="lesson-tasks-title" className="text-base font-semibold">After this video</h2>
          <p className="mt-1 text-sm text-muted">Continue with the quiz or assignment for this module.</p>
          <ul className="mt-3 divide-y divide-border">
            {moduleQuizzes.map((quiz) => <li key={quiz.id}>
              <Link href={`/quiz/${quiz.id}`} className="flex min-h-12 items-center gap-3 rounded-xl px-2 py-3 hover:bg-surface-2">
                <Sparkles className="h-5 w-5 shrink-0 text-warning" />
                <span className="min-w-0 flex-1 font-medium">{quiz.title}</span>
                {quizBadge(activities.best[quiz.id])}
                <ArrowRight className="h-4 w-4 shrink-0 text-subtle" />
              </Link>
            </li>)}
            {moduleAssignments.map((assignment) => <li key={assignment.id}>
              <Link href={`/assignments/${assignment.id}`} className="flex min-h-12 items-center gap-3 rounded-xl px-2 py-3 hover:bg-surface-2">
                <ClipboardList className="h-5 w-5 shrink-0 text-primary" />
                <span className="min-w-0 flex-1 font-medium">{assignment.title}</span>
                {submissionBadge(activities.submissions[assignment.id], assignment)}
                <ArrowRight className="h-4 w-4 shrink-0 text-subtle" />
              </Link>
            </li>)}
          </ul>
        </section>}

        <div className="mt-5 flex flex-wrap items-start justify-between gap-4">
          <div>
            <div className="text-sm font-medium text-primary">{mod.label} · {mod.title} · Lesson {lesson.idx} of {mod.lessons.length}</div>
            <h1 className="mt-1 text-2xl font-semibold">{lesson.title}</h1>
            <div className="mt-3 flex items-center gap-3">
              <Avatar name="Chirag Shetty" size="h-8 w-8 text-xs" />
              <div className="text-sm">
                <div className="font-medium">Chirag Shetty</div>
                <div className="text-xs text-muted">Founder, Beyond Tatva</div>
              </div>
              {xp > 0 && <Badge tone="warning"><Zap className="h-3 w-3" /> +{xp} AI points earned</Badge>}
            </div>
          </div>
          <div role="status" className={`inline-flex items-center gap-2 rounded-full px-3 py-2 text-sm font-medium ${done ? "bg-success-soft text-success" : "bg-surface-2 text-muted"}`}>
            {done ? <><CircleCheck className="h-4 w-4" /> Completed ✓</> : watchSeconds > 0 ? watchedPct == null ? <span title="The video length is unavailable, so a percentage cannot be calculated.">–</span> : `${watchedPct}% watched` : "Not started"}
          </div>
          {saveError && <p role="alert" className="w-full text-sm text-danger">{saveError}</p>}
        </div>

        <div className="mt-6 border-b border-border">
          <div className="flex gap-6">
            {tabs.map((t) => (
              <button key={t} onClick={() => setTab(t)} className={`-mb-px min-h-11 min-w-11 border-b-2 pb-2 text-sm font-medium transition ${tab === t ? "border-primary text-primary" : "border-transparent text-muted hover:text-fg"}`}>
                {t}
              </button>
            ))}
          </div>
        </div>

        <div className="py-5">
          {tab === "Overview" && (
            <div className="max-w-2xl space-y-3 text-sm leading-relaxed text-muted">
              <RichText text={lesson.description} />
              {adminPreview && video ? <p>Admin preview · Watching here does not count toward student progress.</p> : autoTracked
                ? <p>Your progress saves as you watch. The lesson completes automatically after you watch 90%. Quick questions inside the video earn 10 AI points each, and finishing every video in a module earns 100 AI points.</p>
                : video ? <p>This video can&apos;t be tracked on its own yet, so the lesson won&apos;t tick itself off. You can still watch it and move on.</p>
                : <p>The video for this lesson is being uploaded. Check back soon.</p>}
            </div>
          )}
          {tab === "Notes" && (
            <div>
              <textarea value={notes} onChange={(e) => { setNotes(e.target.value); setSaved(false); }} rows={8}
                placeholder="Write down what you learned in your own words. Notes are saved on this device." className="input resize-y leading-relaxed" />
              <div className="mt-2 text-xs text-muted">{saved ? "Saved" : "Saving…"}</div>
            </div>
          )}
        </div>

        <div className="flex justify-between gap-3 border-t border-border pt-5">
          {prev ? <Link href={`/watch/${course.id}?lesson=${encodeURIComponent(prev.id)}`} className="btn-secondary"><ArrowLeft className="h-4 w-4" /> Previous</Link> : <span />}
          <Link href={after.href} className={done || next ? "btn-primary" : "btn-secondary"}>{after.label} <ArrowRight className="h-4 w-4" /></Link>
        </div>
      </div>

      <aside className="card h-fit overflow-hidden xl:sticky xl:top-24">
        <div className="border-b border-border p-4">
          <div className="font-semibold">Course content</div>
          <div className="text-xs text-muted">{course.lessons.filter((l) => l.done).length} of {course.lessonCount} completed</div>
        </div>
        <div className="max-h-[60vh] overflow-y-auto p-2">
          {course.modules.map((m) => {
            const open = adminPreview || canWatch(m, hasAccess);
            return (
              <div key={m.id} className="mb-2">
                <div className="flex items-center gap-1.5 px-2 py-2 text-xs font-semibold uppercase tracking-wider text-subtle">
                  {!open && (isReleased(m) ? <Lock className="h-3 w-3" /> : <CalendarClock className="h-3 w-3" />)}
                  {m.label} · {m.title}
                </div>
                {open ? m.lessons.map((l, li) => (
                  <Link key={l.id} href={`/watch/${course.id}?lesson=${encodeURIComponent(l.id)}`}
                    className={`flex min-h-11 items-center gap-3 rounded-xl px-2 py-2.5 text-sm transition ${l.id === lesson.id ? "bg-primary-soft text-primary" : "hover:bg-surface-2"}`}>
                    {l.done ? <CircleCheck className="h-4 w-4 shrink-0 text-success" /> : <PlayCircle className="h-4 w-4 shrink-0 opacity-60" />}
                    <span className="flex-1 font-medium">{li + 1}. {l.title}</span>
                    <span className="text-xs text-muted">{l.mins}m</span>
                  </Link>
                )) : (
                  <Link href={isReleased(m) ? "/unlock" : `/course/${m.n}`} className="mx-2 flex min-h-11 items-center rounded-xl border border-dashed border-border px-3 py-2 text-xs text-muted hover:bg-surface-2">
                    {isReleased(m) ? "Unlock to watch" : isComingSoon(m) ? "Coming soon" : `Premieres Sun ${new Date(m.release).toLocaleDateString("en-IN", { day: "numeric", month: "short", timeZone: "Asia/Kolkata" })}, 10 AM`}
                  </Link>
                )}
              </div>
            );
          })}
        </div>
      </aside>
    </div>
  );
}

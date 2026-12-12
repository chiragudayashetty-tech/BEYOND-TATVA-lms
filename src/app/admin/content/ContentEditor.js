"use client";

import { parseVideo, tracksProgress } from "@/lib/video";

import { useActionState, useState } from "react";
import { ArrowDown, ArrowUp, CalendarClock, ChevronDown, CircleCheck, Film, Gift, Plus, Save, Trash2, Video } from "lucide-react";
import { Badge } from "@/components/ui";
import { deleteLesson, deleteModule, moveModule, saveCourse, saveLesson, saveModule } from "../actions";
import ResourceManager from "./ResourceManager";
import ThumbnailField from "./ThumbnailField";
import { DeleteButton } from "../StudioAction";

// "2026-11-01T12:30:00Z" → "2026-11-01T18:00" (IST wall time for datetime-local inputs)
const toIstInput = (iso) => {
  if (!iso) return "";
  const d = new Date(new Date(iso).getTime() + 330 * 60000);
  return d.toISOString().slice(0, 16);
};

function Status({ state }) {
  if (!state) return null;
  return state.ok
    ? <span className="inline-flex items-center gap-1 text-sm text-success"><CircleCheck className="h-4 w-4" /> Saved</span>
    : <span role="alert" className="text-sm text-danger">{state.error}</span>;
}

function Field({ label, children, hint }) {
  return (
    <label className="block">
      <span className="label">{label}</span>
      {children}
      {hint && <span className="mt-1 block text-xs text-muted">{hint}</span>}
    </label>
  );
}

const fmtIst = (d) => new Date(d).toLocaleString("en-IN", { day: "numeric", month: "short", hour: "numeric", minute: "2-digit", timeZone: "Asia/Kolkata" });

function CourseForm({ course }) {
  const [state, action, pending] = useActionState(saveCourse, null);
  return (
    <form action={action} className="card space-y-4 p-5">
      <div className="flex items-center justify-between"><h2 className="font-semibold"><span aria-hidden="true" className="mr-2 inline-block size-2 rounded-full bg-teach align-middle" />Course details</h2><Status state={state} /></div>
      <div className="grid gap-4 sm:grid-cols-2">
        <Field label="Title"><input name="title" className="input" defaultValue={course.title} required /></Field>
        <Field label="Price (₹, one time)" hint="What parents pay. Updates the website and both checkouts within a few seconds."><input name="price" type="number" min={1} max={100000} required className="input" defaultValue={course.price} /></Field>
        <Field label="Original price (₹, shown crossed out)" hint="Optional. Leave empty to hide the crossed-out price and the Save % badge."><input name="list_price" type="number" min={1} max={100000} className="input" defaultValue={course.listPrice ?? ""} /></Field>
      </div>
      <Field label="Tagline"><input name="tagline" className="input" defaultValue={course.tagline} /></Field>
      <Field label="Description"><textarea name="description" rows={8} className="input" defaultValue={course.description} /></Field>
      <p className="-mt-2 text-xs text-muted">Shown as you type it: press Enter for a new line, leave an empty line between sections, start a line with &quot;- &quot; for a bullet point, and put **two stars** around words to make them bold.</p>
      <Field label="Hero video URL" hint="Plays muted on the course page and landing page."><input name="hero" className="input" defaultValue={course.hero ?? ""} placeholder="https://…" /></Field>
      <button disabled={pending} className="btn-primary"><Save className="h-4 w-4" /> {pending ? "Saving…" : "Save course"}</button>
    </form>
  );
}

function LessonForm({ lesson, chapterId, video, onDone }) {
  const [state, action, pending] = useActionState(async (prev, fd) => {
    const r = await saveLesson(prev, fd);
    if (r.ok && !lesson) onDone?.();
    return r;
  }, null);
  const [link, setLink] = useState(video ?? "");
  const kind = parseVideo(link);
  const kindName = { file: "Video file", youtube: "YouTube", drive: "Google Drive", vimeo: "Vimeo", bunny: "Bunny Stream" }[kind?.kind];
  return (
    <form action={action} className="grid gap-3 rounded-xl border border-border bg-surface p-3 sm:grid-cols-[1fr_90px]">
      {lesson && <input type="hidden" name="id" value={lesson.id} />}
      {!lesson && <input type="hidden" name="chapter" value={chapterId} />}
      <input name="title" className="input" defaultValue={lesson?.title} placeholder="Lesson title" required aria-label="Lesson title" />
      <input name="minutes" type="number" min={0} className="input" defaultValue={lesson?.mins ?? ""} placeholder="Min" aria-label="Minutes" />
      <div className="sm:col-span-2">
        <div className="flex items-center gap-2 rounded-xl border border-border bg-surface px-3">
          <Video className="h-4 w-4 shrink-0 text-subtle" />
          <input name="video" className="w-full bg-transparent py-2.5 text-sm outline-none placeholder:text-subtle" value={link} onChange={(e) => setLink(e.target.value)} placeholder="Video link: YouTube, Google Drive, Vimeo, Bunny Stream or .mp4" aria-label="Video URL" />
        </div>
        {link.trim() && (
          <p className={`mt-1 text-xs ${kind ? "text-muted" : "text-danger"}`}>
            {kind ? `${kindName} · ${tracksProgress(kind) ? "tracks watch time" : "students mark complete themselves"}` : "Can't play this link. Use a YouTube, Google Drive, Vimeo, Bunny Stream or .mp4 link."}
          </p>
        )}
      </div>
      <textarea name="description" rows={2} className="input sm:col-span-2" defaultValue={lesson?.description ?? ""} placeholder="What students will learn (shown under the video)" aria-label="Description" />
      <div className="flex flex-wrap items-center gap-2 sm:col-span-2">
        <button disabled={pending} className="btn-primary px-3 py-2">{pending ? "Saving…" : lesson ? "Save lesson" : "Add lesson"}</button>
        {lesson && (
          <DeleteButton label={`the lesson "${lesson.title}"`} action={(typed) => deleteLesson(lesson.id, typed)}><Trash2 className="h-4 w-4" /> Delete</DeleteButton>
        )}
        <Status state={state} />
      </div>
    </form>
  );
}

function ModuleEditor({ m, videos, files, open, onToggle }) {
  const [state, action, pending] = useActionState(saveModule, null);
  const [adding, setAdding] = useState(false);
  const withVideo = m.lessons.filter((l) => videos[l.id]).length;

  return (
    <li className="card overflow-hidden">
      <button onClick={onToggle} className="flex w-full items-center gap-3 p-4 text-left transition hover:bg-surface-2">
        <span className="grid h-9 w-9 shrink-0 place-items-center rounded-lg bg-teach-soft text-sm font-semibold text-teach">{m.n}</span>
        <div className="min-w-0 flex-1">
          <div className="truncate font-semibold">{m.title}</div>
          <div className="flex flex-wrap items-center gap-x-3 text-xs text-muted">
            {m.week ? (
              <span className="inline-flex items-center gap-1"><CalendarClock className="h-3 w-3" />Week {m.week} · Batch 1 opens {m.batch1Opens && new Date(m.batch1Opens).getUTCFullYear() < 2099 ? fmtIst(m.batch1Opens) : "Coming soon"} · later batches on their Sunday</span>
            ) : (
              <span className="inline-flex items-center gap-1"><CalendarClock className="h-3 w-3" />{m.release ? fmtIst(m.release) : "No date"}</span>
            )}
            <span className="inline-flex items-center gap-1"><Film className="h-3 w-3" />{withVideo}/{m.lessons.length} videos</span>
          </div>
        </div>
        {m.free && <Badge tone="success"><Gift className="h-3 w-3" /> Free</Badge>}
        <ChevronDown className={`h-4 w-4 text-muted transition ${open ? "rotate-180" : ""}`} />
      </button>

      {open && (
        <div className="space-y-5 border-t border-border bg-surface-2/50 p-4">
          <form action={action} className="grid gap-3 sm:grid-cols-2">
            <input type="hidden" name="id" value={m.id} />
            <Field label="Module title"><input name="title" className="input" defaultValue={m.title} required /></Field>
            <Field label="Content ready from (IST)" hint="Modules with a week open on each batch's Sunday 10 AM, never before this. 2099 = Coming soon."><input name="release" type="datetime-local" className="input" defaultValue={toIstInput(m.release)} /></Field>
            <Field label="Week in the course" hint="1–12. Empty = same date for everyone (Module 0)."><input name="week" type="number" min="1" max="52" className="input" defaultValue={m.week ?? ""} /></Field>
            <Field label="Week for Batch 1" hint="Only if Batch 1 gets a different order. Empty = same as above."><input name="week1" type="number" min="1" max="52" className="input" defaultValue={m.week1 ?? ""} /></Field>
            <div className="sm:col-span-2"><Field label="Short description"><input name="blurb" className="input" defaultValue={m.blurb} /></Field></div>
            <ThumbnailField moduleId={m.id} initial={m.thumb ?? ""} />
            <label className="flex items-center gap-3 self-end rounded-xl border border-border bg-surface px-3 py-2.5 text-sm">
              <input type="checkbox" name="free" defaultChecked={m.free} className="h-4 w-4 accent-[var(--primary)]" />
              Free for everyone with an account
            </label>
            <div className="flex flex-wrap items-center gap-2 sm:col-span-2">
              <button disabled={pending} className="btn-primary px-3 py-2"><Save className="h-4 w-4" /> {pending ? "Saving…" : "Save module"}</button>
              <button type="button" onClick={() => moveModule(m.id, -1)} className="btn-secondary px-3 py-2" aria-label="Move module up"><ArrowUp className="h-4 w-4" /> Up</button>
              <button type="button" onClick={() => moveModule(m.id, 1)} className="btn-secondary px-3 py-2" aria-label="Move module down"><ArrowDown className="h-4 w-4" /> Down</button>
              <DeleteButton label={`Module ${m.n} and all ${m.lessons.length} of its lessons`} action={(typed) => deleteModule(m.id, typed)}><Trash2 className="h-4 w-4" /> Delete module</DeleteButton>
              <Status state={state} />
            </div>
          </form>

          <ResourceManager chapterId={m.id} files={files} />

          <div>
            <div className="mb-2 text-sm font-semibold"><span aria-hidden="true" className="mr-2 inline-block size-2 rounded-full bg-teach align-middle" />Lessons</div>
            <div className="space-y-2">
              {m.lessons.map((l) => <LessonForm key={l.id} lesson={l} video={videos[l.id]} />)}
              {adding
                ? <LessonForm chapterId={m.id} onDone={() => setAdding(false)} />
                : <button onClick={() => setAdding(true)} className="btn-secondary w-full"><Plus className="h-4 w-4" /> Add lesson</button>}
            </div>
          </div>
        </div>
      )}
    </li>
  );
}

function NewModule() {
  const [state, action, pending] = useActionState(saveModule, null);
  return (
    <form action={action} className="card grid gap-3 p-4 sm:grid-cols-[1fr_220px_auto] sm:items-end">
      <Field label="New module title"><input name="title" className="input" placeholder="Module 7: …" required /></Field>
      <Field label="Premiere (IST)"><input name="release" type="datetime-local" className="input" /></Field>
      <button disabled={pending} className="btn-primary"><Plus className="h-4 w-4" /> {pending ? "Adding…" : "Add module"}</button>
      <div className="sm:col-span-3"><Status state={state} /></div>
    </form>
  );
}

export default function ContentEditor({ course, videos, resources = {} }) {
  const [open, setOpen] = useState(null);
  return (
    <div className="grid gap-6 xl:grid-cols-[1fr_380px] [&>*]:min-w-0">
      <div className="space-y-4">
        <ul className="space-y-3">
          {course.modules.map((m) => (
            <ModuleEditor key={m.id} m={m} videos={videos} files={resources[m.id] ?? []} open={open === m.id} onToggle={() => setOpen(open === m.id ? null : m.id)} />
          ))}
        </ul>
        <NewModule />
      </div>
      <div className="space-y-4">
        <CourseForm course={course} />
        <div className="card p-5 text-sm">
          <h2 className="font-semibold"><span aria-hidden="true" className="mr-2 inline-block size-2 rounded-full bg-teach align-middle" />About videos</h2>
          <p className="mt-2 text-muted">Paste a link into each lesson. YouTube (unlisted), .mp4 and Bunny Stream videos track watch time and complete the lesson automatically at 90%. Google Drive and Vimeo videos play without progress tracking.</p>
          <p className="mt-2 text-muted">Google Drive: set sharing to &quot;Anyone with the link&quot;. Drive limits how many people can stream a file, so use it for testing, not launch.</p>
          <p className="mt-2 text-muted">Unlisted YouTube and Drive links can be shared outside the app. For paid modules, Bunny Stream with signed links is the safer choice.</p>
          <p className="mt-2 text-muted">Students only ever receive a lesson&apos;s video after its module premieres and they have access.</p>
        </div>
      </div>
    </div>
  );
}

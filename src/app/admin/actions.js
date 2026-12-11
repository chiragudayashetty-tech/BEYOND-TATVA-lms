"use server";

import { revalidatePath, updateTag } from "next/cache";
import { COURSE_TAG } from "@/lib/data";
import { studioClient } from "@/lib/supabase/server";
import { COURSE_ID } from "@/lib/catalog";
import { VIDEO_HELP, parseVideo } from "@/lib/video";
import { fetchPayment, razorpayKeys, refundPayment, refundPlan } from "@/lib/razorpay";

// Studio writes. Every action is a public endpoint (anyone can POST to it), so each one first checks that
// the caller is a Studio admin (studioClient → is_admin()); RLS and the admin_* functions check again.

const NOT_ADMIN = { ok: false, error: "Only a Studio admin can do this. Sign in with your Studio account." };

const str = (fd, k) => {
  const v = fd.get(k);
  return typeof v === "string" && v.trim() ? v.trim() : null;
};
const num = (fd, k) => {
  const v = Number(fd.get(k));
  return Number.isFinite(v) ? v : null;
};
// <input type="datetime-local"> gives local IST wall time without a zone.
const istToIso = (v) => (v ? new Date(`${v}:00+05:30`).toISOString() : null);

const friendly = (message) => {
  if (message.includes("courses_list_price_range")) return "The original price must be at least the price (or leave it empty).";
  if (message.includes("courses_price_range") || message.includes("price_inr")) return "Price must be between ₹1 and ₹1,00,000.";
  if (message.includes("row-level security") || message === "Admins only") return NOT_ADMIN.error;
  return message;
};

// After a save. content: course content changed, so the cached catalog and every page (students' too)
// refresh; otherwise only Studio pages do, and the rest of the site keeps its cache.
function refresh({ content = false, path = "/admin" } = {}) {
  if (content) {
    updateTag(COURSE_TAG); // course content is cached across requests (lib/data.js)
    revalidatePath("/", "layout");
  } else {
    revalidatePath(path, "layout");
  }
}

async function apply(supabase, fn, opts) {
  const { error } = (await fn(supabase)) ?? {};
  if (error) return { ok: false, error: friendly(error.message) };
  refresh(opts);
  return { ok: true };
}

// Runs fn(supabase) for a Studio admin.
async function run(fn, opts) {
  const supabase = await studioClient();
  return supabase ? apply(supabase, fn, opts) : NOT_ADMIN;
}

// Calls one database function for a Studio admin and hands back its answer.
async function rpc(fn, args, path = "/admin") {
  const supabase = await studioClient();
  if (!supabase) return NOT_ADMIN;
  const { data, error } = await supabase.rpc(fn, args);
  if (error) return { ok: false, error: friendly(error.message) };
  revalidatePath(path, "layout");
  return { ok: true, data };
}

// Deleting a module, lesson, quiz or assignment also deletes every student's progress, quiz tries or
// hand-ins on it. When students have data there, the exact name must be typed (`typed`) to go ahead.
async function deleteChecked(kind, id, typed, del, opts) {
  const supabase = await studioClient();
  if (!supabase) return NOT_ADMIN;
  const { data: usage, error } = await supabase.rpc("admin_content_usage", { p_kind: kind, p_id: id });
  if (error) return { ok: false, error: friendly(error.message) };
  if (!usage) return { ok: false, error: "Already deleted. Refresh the page." };
  if (usage.students > 0 && String(typed ?? "").trim() !== usage.title.trim()) {
    const what = { module: "progress, quiz tries and hand-ins", lesson: "watch progress", quiz: "quiz tries and AI points", assignment: "hand-ins and marks" }[kind];
    return {
      ok: false, needsName: true, name: usage.title,
      error: `${usage.students} student${usage.students === 1 ? " has" : "s have"} ${what} here. Deleting removes them for good (unpublish instead to just hide it). To delete, type the exact name: ${usage.title}`,
    };
  }
  return apply(supabase, del, opts);
}

// ── Content ─────────────────────────────────────────────────────────────────

export async function saveCourse(_, fd) {
  return run((s) => s.from("courses").update({
    title: str(fd, "title"),
    tagline: str(fd, "tagline"),
    description: str(fd, "description"),
    price_inr: num(fd, "price") || null, // empty or 0 is rejected by the database
    list_price_inr: num(fd, "list_price") || null,
    hero_url: str(fd, "hero"),
  }).eq("id", COURSE_ID), { content: true });
}

// Price only (Studio home → Pricing). The website and both checkouts read it via /api/price.
export async function savePrice(_, fd) {
  const price = num(fd, "price");
  const list = num(fd, "list_price") || null;
  if (!price || price < 1) return { ok: false, error: "Price must be between ₹1 and ₹1,00,000." };
  if (list && list < price) return { ok: false, error: "The original price must be at least the price (or leave it empty)." };
  return run((s) => s.from("courses").update({ price_inr: price, list_price_inr: list }).eq("id", COURSE_ID), { content: true });
}

export async function saveModule(_, fd) {
  const row = {
    title: str(fd, "title"),
    blurb: str(fd, "blurb"),
    release_at: istToIso(str(fd, "release")),
    is_free: fd.get("free") === "on",
    thumbnail_url: str(fd, "thumb"),
    batch_week: num(fd, "week") || null,
    batch1_week: num(fd, "week1") || null,
  };
  if (!row.title) return { ok: false, error: "Give the module a title." };
  const id = str(fd, "id");
  return run(async (s) => {
    if (id) return s.from("chapters").update(row).eq("id", id);
    const { data: last } = await s.from("chapters").select("position").eq("course_id", COURSE_ID).order("position", { ascending: false }).limit(1).maybeSingle();
    return s.from("chapters").insert({ ...row, course_id: COURSE_ID, position: (last?.position ?? -1) + 1 });
  }, { content: true });
}

// Move a module one place up or down (swaps positions with its neighbour). Positions are the module
// numbers in URLs, so students' links shift with it.
export async function moveModule(id, dir) {
  if (!id || ![-1, 1].includes(dir)) return { ok: false, error: "Pick a module." };
  return run(async (s) => {
    const { data: rows, error } = await s.from("chapters").select("id, position").eq("course_id", COURSE_ID).order("position");
    if (error) return { error };
    const i = rows.findIndex((r) => r.id === id), j = i + dir;
    if (i < 0 || j < 0 || j >= rows.length) return { error: null };
    const a = rows[i], b = rows[j];
    const r1 = await s.from("chapters").update({ position: b.position }).eq("id", a.id);
    if (r1.error) return r1;
    return s.from("chapters").update({ position: a.position }).eq("id", b.id);
  }, { content: true });
}

export async function deleteModule(id, typed) {
  return deleteChecked("module", id, typed, (s) => s.from("chapters").delete().eq("id", id), { content: true });
}

export async function saveLesson(_, fd) {
  const id = str(fd, "id");
  const row = { title: str(fd, "title"), minutes: num(fd, "minutes"), description: str(fd, "description") };
  if (!row.title) return { ok: false, error: "Give the lesson a title." };
  const video = str(fd, "video");
  if (video && !parseVideo(video)) return { ok: false, error: `That video link won't play. ${VIDEO_HELP}` };
  return run(async (s) => {
    let lessonId = id;
    if (id) {
      const { error } = await s.from("lessons").update(row).eq("id", id);
      if (error) return { error };
    } else {
      const chapterId = str(fd, "chapter");
      const { data: last } = await s.from("lessons").select("position").eq("course_id", COURSE_ID).order("position", { ascending: false }).limit(1).maybeSingle();
      const { data, error } = await s.from("lessons").insert({ ...row, course_id: COURSE_ID, chapter_id: chapterId, position: (last?.position ?? 0) + 1 }).select("id").single();
      if (error) return { error };
      lessonId = data.id;
    }
    if (video) return s.from("lesson_media").upsert({ lesson_id: lessonId, video_url: video });
    return s.from("lesson_media").delete().eq("lesson_id", lessonId);
  }, { content: true });
}

export async function deleteLesson(id, typed) {
  return deleteChecked("lesson", id, typed, (s) => s.from("lessons").delete().eq("id", id), { content: true });
}

// ── Schools, classes, people ────────────────────────────────────────────────

export async function createSchool(_, fd) {
  const name = str(fd, "name");
  if (!name) return { ok: false, error: "Enter the school's name." };
  const slug = name.replace(/[^A-Za-z]/g, "").slice(0, 4).toUpperCase() || "SCH";
  const rand = () => Math.random().toString(36).slice(2, 5).toUpperCase();
  return run((s) => s.from("schools").insert({ name, city: str(fd, "city"), code: `${slug}-${rand()}`, teacher_code: `${slug}-T-${rand()}${rand()}` }));
}

export async function createClass(_, fd) {
  const row = { school_id: str(fd, "school"), name: str(fd, "name"), grade: num(fd, "grade"), teacher_id: str(fd, "teacher") };
  if (!row.school_id || !row.name || !row.grade) return { ok: false, error: "Pick a school, name the class and choose a grade." };
  return run((s) => s.from("classes").insert(row));
}

// Free full access from Studio. Never overwrites access the student already has (a payment or a key keeps
// its own record, which refunds rely on).
export async function grantAccess(studentId) {
  if (!studentId) return { ok: false, error: "Pick a student." };
  const res = await run((s) => s.from("course_access").upsert(
    { student_id: studentId, course_id: COURSE_ID, source: "admin" },
    { onConflict: "student_id,course_id", ignoreDuplicates: true },
  ));
  return res.ok ? { ok: true, message: "Full course access given." } : res;
}

// Moves every course a duplicate account has (paid, key or admin) to the student's real account.
export async function moveAccess(_, fd) {
  const from = str(fd, "from");
  const to = str(fd, "to");
  if (!from || !to) return { ok: false, error: "Pick both accounts." };
  if (from === to) return { ok: false, error: "Pick two different accounts." };
  return run((s) => s.rpc("admin_move_access", { p_from: from, p_to: to }));
}

// ── Enrollments (payments happen on /unlock and /pay) ───────────────────────

const statusText = { claimed: "Unlocked on the student's account.", pending: "Saved. It unlocks when the student signs in with that email or phone.",
  duplicate: "That reference was already recorded.", already_claimed: "That reference was already recorded and unlocked.", already_revoked: "That reference was refunded earlier." };

export async function addEnrollment(_, fd) {
  const email = str(fd, "email");
  const phone = str(fd, "phone");
  if (!email && !phone) return { ok: false, error: "Enter the student's email or the parent's phone." };
  const rupees = num(fd, "amount");
  const res = await rpc("admin_record_purchase", {
    p_email: email, p_phone: phone, p_student_name: str(fd, "student"), p_parent_name: str(fd, "parent"),
    p_amount_paise: rupees ? Math.round(rupees * 100) : null, p_reference: str(fd, "reference"),
  });
  return res.ok ? { ok: true, message: statusText[res.data] ?? "Saved." } : res;
}

// Website payments (reference = Razorpay payment id): send the full amount back through Razorpay, then
// remove access. Manual entries (UPI, cash, school): only remove access; the money goes back outside the app.
export async function revokeEnrollment(reference) {
  if (typeof reference !== "string" || !reference) return { ok: false, error: "Nothing selected." };
  const supabase = await studioClient();
  if (!supabase) return NOT_ADMIN;
  const revoke = (s) => s.rpc("admin_revoke_purchase", { p_reference: reference });
  if (reference.startsWith("pay_")) {
    const keys = razorpayKeys();
    if (!keys) return { ok: false, error: "Razorpay keys are not set, so no refund was made." };
    const got = await fetchPayment(keys, reference).catch(() => null);
    if (!got?.ok) return { ok: false, error: "Couldn't reach Razorpay. No refund was made; try again." };
    const plan = refundPlan(got.data);
    if (plan.error) return { ok: false, error: plan.error };
    if (plan.action === "refund") {
      const r = await refundPayment(keys, reference, plan.amount, { reason: "Refunded from Studio" }).catch(() => null);
      if (!r?.ok) return { ok: false, error: `Razorpay refused the refund: ${r?.data?.error?.description ?? "no reply"}. Access was not removed.` };
    }
    const res = await apply(supabase, revoke);
    if (!res.ok) return { ...res, error: `Money was refunded, but removing access failed: ${res.error}` };
    return { ok: true, message: plan.action === "refund" ? `Refunded ₹${(plan.amount / 100).toLocaleString("en-IN")} and removed access.` : "Already refunded in Razorpay. Access removed." };
  }
  const res = await apply(supabase, revoke);
  return res.ok ? { ok: true, message: "Access removed." } : res;
}

// Delete an enrollment (test rows, mistakes) and the course access it gave. No money moves.
export async function deleteEnrollment(id) {
  if (typeof id !== "string" || !id) return { ok: false, error: "Nothing selected." };
  const res = await rpc("admin_delete_purchase", { p_id: id }, "/admin/enrollments");
  return res.ok ? { ok: true, message: res.data === "access_removed" ? "Deleted. Course access removed." : "Deleted." } : res;
}

// Older website payments: fetch where the money came from (UPI ID, method, payer phone…) from Razorpay.
export async function fetchPayDetails() {
  const supabase = await studioClient();
  if (!supabase) return NOT_ADMIN;
  const keys = razorpayKeys();
  if (!keys) return { ok: false, error: "Razorpay keys are not set." };
  const { data: rows, error } = await supabase.from("purchases").select("reference").like("reference", "pay\\_%").is("pay_details", null).limit(25);
  if (error) return { ok: false, error: friendly(error.message) };
  const { createAdminClient } = await import("@/lib/supabase/admin");
  const { savePayDetails } = await import("@/lib/pay-details");
  const admin = createAdminClient();
  let done = 0;
  for (const r of rows ?? []) {
    const got = await fetchPayment(keys, r.reference).catch(() => null);
    if (got?.ok) { await savePayDetails(admin, got.data); done++; }
  }
  revalidatePath("/admin/enrollments");
  const left = (rows ?? []).length - done;
  return { ok: true, message: rows?.length ? `Filled in ${done} payment${done === 1 ? "" : "s"}${left ? `, ${left} couldn't be fetched` : ""}.` : "Every website payment already has its details." };
}

export async function assignEnrollment(_, fd) {
  const purchase = str(fd, "purchase");
  const student = str(fd, "student");
  if (!purchase || !student) return { ok: false, error: "Pick a student." };
  const res = await run((s) => s.rpc("admin_assign_purchase", { p_purchase: purchase, p_student: student }));
  return res.ok ? { ok: true, message: "Unlocked." } : res;
}

// Student data rights (DPDP): export everything we hold, or delete the account and its uploads.
export async function exportStudent(studentId) {
  const res = await rpc("admin_export_student", { p_student: studentId });
  return res.ok ? { ok: true, data: res.data } : res;
}

export async function deleteStudent(studentId, confirmName) {
  const supabase = await studioClient();
  if (!supabase) return NOT_ADMIN;
  const { data: files, error } = await supabase.rpc("admin_delete_student", { p_student: studentId, p_confirm_name: confirmName });
  if (error) return { ok: false, error: friendly(error.message) };
  let filesNote = "";
  // Every file in the student's own folder (not only the ones still attached: an upload that was never handed in
  // stays there too). Payment proofs are payment records and are kept.
  try {
    const { createAdminClient } = await import("@/lib/supabase/admin");
    const bucket = createAdminClient().storage.from("submissions");
    const all = new Set(files ?? []);
    const walk = async (prefix, depth) => {
      for (let offset = 0; ; offset += 1000) {
        const { data, error: listError } = await bucket.list(prefix, { limit: 1000, offset });
        if (listError) throw listError;
        for (const it of data ?? []) {
          const path = `${prefix}/${it.name}`;
          if (it.id === null) { if (depth < 4) await walk(path, depth + 1); } else all.add(path);
        }
        if (!data || data.length < 1000) break;
      }
    };
    if (/^[0-9a-f-]{36}$/i.test(String(studentId))) await walk(String(studentId), 0);
    const paths = [...all].filter((p) => String(p).startsWith(`${studentId}/`) || (files ?? []).includes(p));
    for (let i = 0; i < paths.length; i += 100) {
      const { error: rmError } = await bucket.remove(paths.slice(i, i + 100));
      if (rmError) throw rmError;
    }
  } catch (e) {
    filesNote = ` Uploaded files were not all removed (${e?.message || "storage error"}); remove the folder ${studentId}/ in Supabase Storage.`;
  }
  revalidatePath("/admin", "layout");
  return { ok: true, message: `Deleted.${filesNote}` };
}

// Teachers: revoke or restore access (ends course access and student visibility).
export async function setTeacherRevoked(teacherId, revoked) {
  const res = await run((s) => s.rpc("admin_set_teacher_revoked", { p_teacher: teacherId, p_revoked: revoked }));
  return res.ok ? { ok: true, message: revoked ? "Teacher access removed." : "Teacher access restored." } : res;
}

// Parent-phone match (unverified): Studio confirms the suggested student.
export async function approveSuggestion(purchaseId) {
  const res = await run((s) => s.rpc("admin_approve_suggestion", { p_purchase: purchaseId }));
  return res.ok ? { ok: true, message: "Unlocked." } : res;
}

// ── Quizzes ─────────────────────────────────────────────────────────────────

export async function saveQuiz(_, fd) {
  const row = {
    chapter_id: str(fd, "chapter"),
    title: str(fd, "title"),
    pass_percent: num(fd, "pass") ?? 60,
    published: fd.get("published") === "on",
  };
  if (!row.chapter_id || !row.title) return { ok: false, error: "Give the quiz a title." };
  const id = str(fd, "id");
  return run((s) => (id ? s.from("quizzes").update(row).eq("id", id) : s.from("quizzes").insert(row)));
}

// Give a student both tries back on a quiz (admin_reset_quiz_attempts checks the admin role).
export async function resetQuizTries(quizId, studentId) {
  return run((s) => s.rpc("admin_reset_quiz_attempts", { p_quiz: quizId, p_student: studentId }));
}

export async function deleteQuiz(id, typed) {
  return deleteChecked("quiz", id, typed, (s) => s.from("quizzes").delete().eq("id", id));
}

export async function saveQuestion(_, fd) {
  // Blank options are dropped; the "correct" radio refers to the typed list, so remap its index.
  const typed = fd.getAll("option").map((o) => String(o).trim());
  const picked = fd.get("correct") === null ? null : Number(fd.get("correct"));
  const options = typed.filter(Boolean);
  const correct = picked != null && typed[picked] ? typed.slice(0, picked).filter(Boolean).length : null;
  const row = { quiz_id: str(fd, "quiz"), position: num(fd, "position") ?? 0, prompt: str(fd, "prompt"), options, correct_index: correct, explanation: str(fd, "explanation") };
  if (!row.prompt) return { ok: false, error: "Write the question." };
  if (options.length < 2) return { ok: false, error: "Add at least two answer options." };
  if (correct == null || correct < 0 || correct >= options.length) return { ok: false, error: "Pick which option is correct." };
  const id = str(fd, "id");
  return run((s) => (id ? s.from("quiz_questions").update(row).eq("id", id) : s.from("quiz_questions").insert(row)));
}

export async function deleteQuestion(id) {
  return run((s) => s.from("quiz_questions").delete().eq("id", id));
}

// ── Assignments ─────────────────────────────────────────────────────────────

export async function saveAssignment(_, fd) {
  const row = {
    chapter_id: str(fd, "chapter"),
    title: str(fd, "title"),
    instructions: str(fd, "instructions"),
    allow_text: fd.get("allow_text") === "on",
    allow_link: fd.get("allow_link") === "on",
    allow_files: fd.get("allow_files") === "on",
    max_marks: num(fd, "max_marks") ?? 10,
    due_at: istToIso(str(fd, "due")),
    published: fd.get("published") === "on",
  };
  if (!row.chapter_id || !row.title) return { ok: false, error: "Give the assignment a title." };
  if (!row.allow_text && !row.allow_link && !row.allow_files) return { ok: false, error: "Allow at least one way to answer." };
  const id = str(fd, "id");
  return run((s) => (id ? s.from("assignments").update(row).eq("id", id) : s.from("assignments").insert(row)));
}

export async function deleteAssignment(id, typed) {
  return deleteChecked("assignment", id, typed, (s) => s.from("assignments").delete().eq("id", id));
}

export async function gradeSubmission(_, fd) {
  const back = fd.get("action") === "return";
  return run((s) => s.rpc("grade_submission", {
    p_submission: str(fd, "id"), p_marks: back ? null : num(fd, "marks"), p_feedback: str(fd, "feedback"), p_return: back,
  }));
}

// ── Leads ───────────────────────────────────────────────────────────────────
// Deleting a lead also removes every other lead with the same phone and its CRM notes.
// Deleted leads go to a trash for 30 days (Pipeline → Trash) and can be restored with their notes.
async function leadRpc(fn, args, label) {
  const res = await rpc(fn, args, "/admin/pipeline");
  if (!res.ok) return res;
  const n = res.data ?? 0;
  return { ok: true, message: `${label}: ${n} lead${n === 1 ? "" : "s"} moved to the trash (restore within 30 days).` };
}
export async function deleteLeads(ids) {
  if (!Array.isArray(ids) || ids.length === 0) return { ok: false, error: "Nothing selected." };
  return leadRpc("admin_delete_leads", { p_ids: ids }, "Deleted");
}
export async function clearLeads(confirm, source = null) {
  return leadRpc("admin_clear_leads", { p_confirm: confirm, p_course: COURSE_ID, p_source: source }, "Cleared");
}
export async function dedupeLeads() {
  return leadRpc("admin_dedupe_leads", { p_course: COURSE_ID }, "Duplicates removed");
}

// Merge other leads into one: the kept lead fills its empty fields from them and takes their notes.
export async function mergeLeads(keepId, mergeIds) {
  if (!keepId || !Array.isArray(mergeIds) || mergeIds.length === 0) return { ok: false, error: "Nothing to merge." };
  const supabase = await studioClient();
  if (!supabase) return NOT_ADMIN;
  for (const id of mergeIds) {
    const { error } = await supabase.rpc("admin_merge_leads", { p_keep: keepId, p_merge: id });
    if (error) return { ok: false, error: friendly(error.message) };
  }
  revalidatePath("/admin/pipeline", "layout");
  return { ok: true, message: `Merged ${mergeIds.length} lead${mergeIds.length === 1 ? "" : "s"} into this one.` };
}

// Same child, two leads (name match, different phone): "Same child" merges into keepId; no keepId = different children.
export async function resolveNameDuplicate(leadId, keepId = null) {
  if (!leadId) return { ok: false, error: "Nothing selected." };
  const res = await rpc("admin_resolve_name_duplicate", { p_lead: leadId, p_keep: keepId }, "/admin/pipeline");
  return res.ok ? { ok: true, message: res.data === "merged" ? "Merged. The sheet updates within an hour." : "Kept as a separate child." } : res;
}

export async function restoreLead(id) {
  const res = await rpc("admin_restore_lead", { p_id: id }, "/admin/pipeline");
  return res.ok ? { ok: true, message: "Restored." } : res;
}

// Fix a lead's details; school = an LMS school id, or "other" + a typed name. move: the linked account moves too.
export async function editLead(_, fd) {
  const id = str(fd, "id"), pick = str(fd, "school");
  if (!id) return { ok: false, error: "Nothing selected." };
  const res = await rpc("admin_edit_lead", {
    p_lead: id, p_student_name: str(fd, "student_name"), p_parent_name: str(fd, "parent_name"),
    p_grade: num(fd, "grade") || null, p_section: str(fd, "section"),
    p_school: pick && pick !== "other" ? pick : null, p_school_name: pick === "other" ? str(fd, "school_name") : null,
    p_move_account: fd.get("move") === "on",
  }, "/admin");
  if (!res.ok) return res;
  const d = res.data ?? {};
  return { ok: true, message: ["Saved.", d.account_moved && `Student account moved to ${d.school ?? "no school"}.`,
    d.classes_left > 0 && `Removed from ${d.classes_left} class${d.classes_left > 1 ? "es" : ""} at the old school.`].filter(Boolean).join(" ") };
}

// Offline leads (typed in or pasted).
export async function addLead(_, fd) {
  const res = await rpc("admin_add_lead", {
    p_phone: str(fd, "phone"), p_source: str(fd, "source") ?? "manual",
    p_parent_name: str(fd, "parent_name"), p_student_name: str(fd, "student_name"),
    p_grade: num(fd, "grade") || null, p_school_name: str(fd, "school_name"), p_note: str(fd, "note"), p_course: COURSE_ID,
  }, "/admin/pipeline");
  return res.ok ? { ok: true, message: res.data === "saved" ? "Lead added." : "That phone is already a lead from this source." } : res;
}
export async function importLeads(rows, source) {
  return rpc("admin_import_leads", { p_rows: rows, p_source: source || "import", p_course: COURSE_ID }, "/admin/pipeline");
}

// ── School outreach (outreach_schools; the School Outreach sheet syncs the same rows) ──

const outreach = (fn) => run(fn, { path: "/admin" });
const outreachFields = (fd) => ({
  name: str(fd, "name"),
  area: str(fd, "area"),
  contact: str(fd, "contact"),
  phone: str(fd, "phone"),
  status: str(fd, "status"),
  after_status: str(fd, "after_status"),
  next_step: str(fd, "next_step"),
  next_date: str(fd, "next_date"),
  notes: str(fd, "notes"),
});

export async function saveOutreachSchool(_, fd) {
  const row = outreachFields(fd);
  if (!row.name) return { ok: false, error: "Enter the school name." };
  const id = str(fd, "id");
  return outreach((s) => (id ? s.from("outreach_schools").update(row).eq("id", id) : s.from("outreach_schools").insert(row)));
}

// kind = "call" | "visit": bumps the counter and adds a dated line to the history.
export async function logOutreach(id, kind, note) {
  if (!["call", "visit"].includes(kind)) return { ok: false, error: "Unknown activity." };
  return outreach(async (s) => {
    const { data, error } = await s.from("outreach_schools").select("calls, visits, history").eq("id", id).single();
    if (error) return { error };
    const day = new Date().toLocaleDateString("en-IN", { timeZone: "Asia/Kolkata", day: "numeric", month: "short" });
    const line = `${day}: ${kind}${note?.trim() ? ` – ${note.trim().slice(0, 200)}` : ""}`;
    const history = [line, data.history].filter(Boolean).join("\n").slice(0, 4000);
    const col = kind === "call" ? "calls" : "visits";
    return s.from("outreach_schools").update({ [col]: data[col] + 1, history }).eq("id", id);
  });
}

export async function deleteOutreachSchool(id) {
  return outreach((s) => s.from("outreach_schools").delete().eq("id", id));
}

// Studio → Today: one Log form for schools and leads.
//   school: a call/visit through logOutreach (WhatsApp counts as a call), then only the fields given.
//   lead:   admin_log_lead_contact (CRM note + lead fields; marks the lead 'studio' so the sheet picks it up).
const isDay = (v) => (/^\d{4}-\d{2}-\d{2}$/.test(v ?? "") ? v : null);
export async function logContact(_, fd) {
  const id = str(fd, "id"), channel = str(fd, "channel"), note = str(fd, "note");
  const fields = { status: str(fd, "status"), next_step: str(fd, "next_step"), next_date: isDay(str(fd, "next_date")) };
  if (str(fd, "kind") === "school") {
    if (!["call", "visit", "whatsapp"].includes(channel)) return { ok: false, error: "Choose call, WhatsApp or visit." };
    const logged = await logOutreach(id, channel === "visit" ? "visit" : "call", channel === "whatsapp" ? `WhatsApp${note ? `: ${note}` : ""}` : note);
    if (!logged.ok) return logged;
    const changes = Object.fromEntries(Object.entries(fields).filter(([, v]) => v));
    if (Object.keys(changes).length) {
      const saved = await outreach((s) => s.from("outreach_schools").update(changes).eq("id", id));
      if (!saved.ok) return saved;
    }
  } else {
    const res = await rpc("admin_log_lead_contact", {
      p_lead: id, p_channel: channel, p_note: note, p_status: fields.status, p_next_step: fields.next_step, p_next_date: fields.next_date,
      p_do_not_contact: fd.get("do_not_contact") === "on" ? true : null,
    });
    if (!res.ok) return res;
  }
  return { ok: true, message: "Saved. The Google Sheet updates within 5 minutes." };
}

// Forgot password on a phone account (until WhatsApp reset codes): Studio makes a temporary password and
// reads it out / sends it to the parent. Students only; never another admin or a teacher.
export async function resetStudentPassword(studentId) {
  if (!(await studioClient())) return NOT_ADMIN;
  const { createAdminClient } = await import("@/lib/supabase/admin");
  const { tempPassword } = await import("@/lib/password-accounts");
  const admin = createAdminClient();
  const { data: target } = await admin.from("profiles").select("role").eq("id", studentId).maybeSingle();
  if (target?.role !== "student") return { ok: false, error: "Passwords can be reset here for students only." };
  const { data: live, error: readError } = await admin.auth.admin.getUserById(studentId);
  if (readError || !live?.user) return { ok: false, error: "Couldn't find this login." };
  const password = tempPassword();
  const { error } = await admin.auth.admin.updateUserById(studentId, {
    password,
    app_metadata: { ...live.user.app_metadata, password_unverified: false },
  });
  if (error) return { ok: false, error: error.message };
  const { loginLabel } = await import("@/lib/login-id");
  console.info("studio password reset", studentId.slice(0, 8));
  return { ok: true, password, login: loginLabel(live.user) };
}

// Class race for a school (school_races). Start = from "start" (IST) or now; replaces any race at that school.
export async function startRace(_, fd) {
  const school = str(fd, "school");
  if (!school) return { ok: false, error: "Pick a school." };
  const hours = num(fd, "hours");
  const grades = fd.getAll("grades").map(Number).filter((g) => [8, 9, 10].includes(g));
  if (!grades.length) return { ok: false, error: "Pick at least one class." };
  return run((s) => s.rpc("admin_start_race", { p_school: school, p_starts: istToIso(str(fd, "start")), p_hours: hours, p_grades: grades }));
}

export async function endRace(schoolId) {
  const res = await run((s) => s.rpc("admin_end_race", { p_school: schoolId }));
  return res.ok ? { ok: true, message: "Race ended." } : res;
}

// Mark / unmark a student as a test account (admin_set_test). Test accounts sit on Pipeline → Test accounts
// and are left out of every Studio number.
export async function setTestAccount(studentId, test) {
  if (!studentId) return { ok: false, error: "Only a signed-in student can be a test account." };
  const res = await run((s) => s.rpc("admin_set_test", { p_student: studentId, p_test: Boolean(test) }));
  return res.ok ? { ok: true, message: test ? "Marked as a test account." : "Now counts as a real student." } : res;
}

// One school = one batch: the Sunday Module 1 opens for every student of that school. Empty = clear.
// Sign-up list: show the school or not, and its place (1 = top; empty = A–Z after the ordered ones).
export async function setSchoolSignup(_, fd) {
  const school = str(fd, "school");
  if (!school) return { ok: false, error: "Pick a school." };
  const raw = str(fd, "order");
  const order = raw === "" ? null : Number(raw);
  if (order !== null && !(Number.isInteger(order) && order >= 0 && order <= 999)) return { ok: false, error: "Order must be a whole number 0 to 999." };
  return run((s) => s.rpc("admin_set_school_signup", { p_school: school, p_show: fd.get("show") === "on", p_order: order }));
}

// School batch: move a module to another week for this school only (empty = default week).
export async function setSchoolModuleWeek(_, fd) {
  const school = str(fd, "school"), chapter = str(fd, "chapter"), raw = str(fd, "week");
  if (!school || !chapter) return { ok: false, error: "Pick a school and a module." };
  const week = raw === "" ? null : Number(raw);
  if (week !== null && !(Number.isInteger(week) && week >= 1 && week <= 12)) return { ok: false, error: "Week must be 1 to 12." };
  return run((s) => s.rpc("admin_set_school_module_week", { p_school: school, p_chapter: chapter, p_week: week }));
}

export async function setSchoolBatch(_, fd) {
  const school = str(fd, "school");
  if (!school) return { ok: false, error: "Pick a school." };
  return run((s) => s.rpc("admin_set_school_batch", { p_school: school, p_start: istToIso(str(fd, "start")) }));
}

// ── Pipeline: select several people at once (Chirag 2026-12-05) ────────────────────────────────────────
// items: [{ lead, student, phone }] from the Pipeline rows. Names and dates are read here, never trusted
// from the browser. Leads go to the 30-day trash; accounts are deleted for good only with typed confirm.
const UUID = /^[0-9a-f-]{36}$/i;
const pick = (items, k) => [...new Set((Array.isArray(items) ? items : []).map((i) => i?.[k]).filter((v) => UUID.test(String(v))))];
const tenOf = (p) => String(p || "").replace(/\D/g, "").slice(-10);

export async function bulkDelete(items, typed = "") {
  const leads = pick(items, "lead"), students = pick(items, "student");
  if (!leads.length && !students.length) return { ok: false, error: "Nothing selected." };
  const supabase = await studioClient();
  if (!supabase) return NOT_ADMIN;
  if (students.length && String(typed).trim() !== `DELETE ${students.length}`)
    return { ok: false, error: `Type DELETE ${students.length} to delete ${students.length} student account${students.length === 1 ? "" : "s"}.` };
  const done = [];
  if (leads.length) {
    const { data, error } = await supabase.rpc("admin_delete_leads", { p_ids: leads });
    if (error) return { ok: false, error: friendly(error.message) };
    done.push(`${data ?? 0} lead${data === 1 ? "" : "s"} moved to the trash`);
  }
  let gone = 0;
  const failed = [];
  for (const id of students) {
    const { data: p } = await supabase.from("profiles").select("full_name").eq("id", id).maybeSingle();
    const res = p?.full_name ? await deleteStudent(id, p.full_name) : { ok: false, error: "no name" };
    if (res.ok) gone++; else failed.push(p?.full_name || id.slice(0, 8));
  }
  if (students.length) done.push(`${gone} account${gone === 1 ? "" : "s"} deleted`);
  revalidatePath("/admin/pipeline", "layout");
  return { ok: failed.length === 0, message: done.join(", ") + ".", error: failed.length ? `${done.join(", ")}. Not deleted: ${failed.join(", ")}.` : undefined };
}

// Same child in several rows: leads merge into one (the one linked to an account, else the oldest), and
// extra accounts are marked as duplicates of the main one (the one with course access, else the oldest).
// Undo: Pipeline → Merged & siblings.
export async function bulkMerge(items) {
  const leads = pick(items, "lead"), students = pick(items, "student");
  if (leads.length + students.length < 2 || (leads.length < 2 && students.length < 2 && !(leads.length && students.length)))
    return { ok: false, error: "Pick at least two rows of the same child." };
  const supabase = await studioClient();
  if (!supabase) return NOT_ADMIN;
  const out = [];
  if (students.length > 1) {
    const [{ data: profs }, { data: access }] = await Promise.all([
      supabase.from("profiles").select("id, created_at, duplicate_of").in("id", students),
      supabase.from("course_access").select("student_id").in("student_id", students),
    ]);
    const paid = new Set((access ?? []).map((a) => a.student_id));
    const main = [...(profs ?? [])].filter((p) => !p.duplicate_of)
      .sort((a, b) => Number(paid.has(b.id)) - Number(paid.has(a.id)) || String(a.created_at).localeCompare(String(b.created_at)))[0];
    if (!main) return { ok: false, error: "These accounts are already merged." };
    for (const id of students.filter((s) => s !== main.id)) {
      const { error } = await supabase.rpc("admin_mark_duplicate_account", { p_duplicate: id, p_main: main.id });
      if (error) return { ok: false, error: friendly(error.message) };
    }
    out.push(`${students.length - 1} account${students.length === 2 ? "" : "s"} merged`);
  }
  if (leads.length > 1) {
    const { data: rows } = await supabase.from("leads").select("id, created_at, student_id").in("id", leads);
    const keep = [...(rows ?? [])].sort((a, b) => Number(Boolean(b.student_id)) - Number(Boolean(a.student_id)) || String(a.created_at).localeCompare(String(b.created_at)))[0];
    if (!keep) return { ok: false, error: "Leads not found." };
    for (const id of leads.filter((l) => l !== keep.id)) {
      const { error } = await supabase.rpc("admin_merge_leads", { p_keep: keep.id, p_merge: id });
      if (error) return { ok: false, error: friendly(error.message) };
    }
    out.push(`${leads.length - 1} lead${leads.length === 2 ? "" : "s"} merged`);
  }
  revalidatePath("/admin/pipeline", "layout");
  return { ok: true, message: `${out.join(", ") || "Nothing to merge"}. Undo under Merged & siblings.` };
}

// Pipeline → Edit selected: change status / school / class / section / next step on many rows at once.
// changes: only the keys set are changed (see admin_bulk_edit_leads). "won" is a sales label, no course access.
export async function bulkEdit(items, changes) {
  const list = (Array.isArray(items) ? items : []).map((i) => ({ lead: i?.lead ?? null, student: i?.student ?? null })).filter((i) => i.lead || i.student);
  if (!list.length) return { ok: false, error: "Nothing selected." };
  const keys = ["outcome", "status", "school_id", "school_name", "move_account", "grade", "section", "next_step", "next_date"];
  const c = Object.fromEntries(Object.entries(changes ?? {}).filter(([k, v]) => keys.includes(k) && v !== undefined));
  if (!Object.keys(c).filter((k) => k !== "move_account").length) return { ok: false, error: "Choose what to change." };
  const res = await rpc("admin_bulk_edit_leads", { p_items: list, p_changes: c, p_course: COURSE_ID }, "/admin/pipeline");
  if (!res.ok) return res;
  const d = res.data ?? {};
  return { ok: true, message: [`Updated ${d.leads} row${d.leads === 1 ? "" : "s"}.`, d.accounts && `${d.accounts} account${d.accounts === 1 ? "" : "s"} moved.`,
    d.skipped && `${d.skipped} skipped (no phone).`].filter(Boolean).join(" ") };
}

// Different children on one parent number: mark that number as siblings (they stop counting as duplicates).
export async function bulkSiblings(items, siblings = true) {
  const phones = (Array.isArray(items) ? items : []).map((i) => tenOf(i?.phone)).filter((p) => /^[6-9]\d{9}$/.test(p));
  const counts = phones.reduce((m, p) => m.set(p, (m.get(p) ?? 0) + 1), new Map());
  const keys = siblings ? [...counts].filter(([, n]) => n > 1).map(([p]) => p) : [...counts.keys()];
  if (!keys.length) return { ok: false, error: siblings ? "Pick two or more children with the same phone number." : "Nothing selected." };
  const supabase = await studioClient();
  if (!supabase) return NOT_ADMIN;
  for (const key of keys) {
    const { error } = await supabase.rpc("admin_mark_siblings", { p_phone_key: key, p_siblings: siblings });
    if (error) return { ok: false, error: friendly(error.message) };
  }
  revalidatePath("/admin/pipeline", "layout");
  return { ok: true, message: siblings ? `Marked as siblings (${keys.length} number${keys.length === 1 ? "" : "s"}).` : "No longer siblings." };
}

export async function unmergeAccount(id) {
  const res = await rpc("admin_unmark_duplicate", { p_duplicate: id }, "/admin/pipeline");
  return res.ok ? { ok: true, message: "Separated again." } : res;
}

// Pipeline → Link to account: tie a lead to the student's account when the phones don't match, so the
// child shows once (the lead's notes and status move onto the account's row). studentId null unlinks.
export async function linkLead(leadId, studentId) {
  if (!leadId) return { ok: false, error: "No lead to link." };
  const res = await rpc("admin_link_lead", { p_lead: leadId, p_student: studentId || null }, "/admin/pipeline");
  return res.ok ? { ok: true, message: studentId ? "Linked to the account." : "Unlinked." } : res;
}

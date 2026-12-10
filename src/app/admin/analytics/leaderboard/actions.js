"use server";

import { revalidatePath } from "next/cache";
import { studioClient } from "@/lib/supabase/server";

// Leaderboard edits. Each action checks the caller is a Studio admin; the admin_* functions check again.
const NOT_ADMIN = { ok: false, error: "Only a Studio admin can do this." };
const UUID = /^[0-9a-f-]{36}$/i;

async function run(call) {
  const supabase = await studioClient();
  if (!supabase) return NOT_ADMIN;
  const { error } = await call(supabase);
  if (error) return { ok: false, error: error.message === "Admins only" ? NOT_ADMIN.error : error.message };
  revalidatePath("/admin/analytics/leaderboard");
  return { ok: true };
}

export async function setHidden(studentId, hidden) {
  if (!UUID.test(studentId)) return { ok: false, error: "Unknown student." };
  return run((s) => s.rpc("admin_set_leaderboard_hidden", { p_student: studentId, p_hidden: Boolean(hidden) }));
}

export async function adjustPoints(_, fd) {
  const studentId = String(fd.get("student") ?? "");
  const points = Number(fd.get("points"));
  const reason = String(fd.get("reason") ?? "").trim();
  if (!UUID.test(studentId)) return { ok: false, error: "Unknown student." };
  if (!Number.isInteger(points) || points === 0 || Math.abs(points) > 1000) return { ok: false, error: "Points must be a whole number between -1000 and 1000, not 0." };
  if (reason.length < 3 || reason.length > 200) return { ok: false, error: "Write a short reason (3 to 200 characters)." };
  return run((s) => s.rpc("admin_adjust_xp", { p_student: studentId, p_points: points, p_reason: reason }));
}

export async function removeAdjustment(id) {
  if (!UUID.test(id)) return { ok: false, error: "Unknown adjustment." };
  return run((s) => s.rpc("admin_delete_xp_adjustment", { p_id: id }));
}

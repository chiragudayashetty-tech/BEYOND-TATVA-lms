import { timingSafeEqual } from "node:crypto";

// Claude connector (MCP over plain JSON-RPC, stateless "streamable HTTP" without streaming).
// The route (src/app/api/mcp/route.js) checks the token and hands a service-role client here.
// Students are minors: tools return only what running the business needs (names, class, contact
// for follow-ups, payments, progress counts). No passwords, consent records, exports or deletes.
// Every call is written to mcp_audit (Studio admins can read it).

export const PROTOCOL = "2025-06-18";
const COURSE = "ai-for-students";

// LMS_MCP_TOKEN, at least 32 characters, compared in constant time. Empty = connector off.
export function mcpTokenValid(given, secret = process.env.LMS_MCP_TOKEN) {
  if (!secret || secret.length < 32 || !given) return false;
  const a = Buffer.from(String(given));
  const b = Buffer.from(secret);
  return a.length === b.length && timingSafeEqual(a, b);
}

const istDay = (d = new Date()) => d.toLocaleDateString("en-CA", { timeZone: "Asia/Kolkata" });
const daysAgo = (n) => new Date(Date.now() - n * 86400_000).toISOString();
const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const day = /^\d{4}-\d{2}-\d{2}$/;
const clean = (v, max = 200) => (typeof v === "string" && v.trim() ? v.trim().slice(0, max) : null);
const int = (v, lo, hi, dflt) => (Number.isInteger(v) && v >= lo && v <= hi ? v : dflt);
// PostgREST "or" filter: strip characters that would change the filter.
const like = (q) => `%${String(q).replace(/[%_,().*\\]/g, " ").trim()}%`;

class ToolError extends Error {}
const need = (cond, msg) => { if (!cond) throw new ToolError(msg); };
const must = ({ data, error }) => { if (error) throw new ToolError(error.message); return data; };

const s = (description) => ({ type: "string", description });
const n = (description) => ({ type: "integer", description });
const obj = (properties = {}, required = []) => ({ type: "object", properties, required, additionalProperties: false });

export const TOOLS = [
  // ── Read ──
  {
    name: "lms_overview", write: false,
    description: "Business snapshot: students, paid enrollments and revenue (last 7/30 days), payments waiting to be matched, new leads, and follow-ups due today (IST).",
    inputSchema: obj(),
    async run(db) {
      const today = istDay();
      const [students, paid30, pending, leads7, leadsDue, schoolsDue] = await Promise.all([
        db.from("profiles").select("id", { count: "exact", head: true }).eq("role", "student").eq("is_test", false),
        db.from("purchases").select("amount_paise, created_at, status").neq("status", "revoked").gte("created_at", daysAgo(30)),
        db.from("purchases").select("id", { count: "exact", head: true }).eq("status", "pending"),
        db.from("leads").select("id", { count: "exact", head: true }).gte("created_at", daysAgo(7)),
        db.from("leads").select("id", { count: "exact", head: true }).lte("next_date", today).eq("do_not_contact", false),
        db.from("outreach_schools").select("id", { count: "exact", head: true }).lte("next_date", today),
      ]);
      const rows = must(paid30) ?? [];
      const since7 = daysAgo(7);
      const sum = (r) => r.reduce((t, x) => t + (x.amount_paise ?? 0), 0) / 100;
      return {
        today_ist: today,
        students: students.count,
        enrollments_30d: rows.length, revenue_inr_30d: sum(rows),
        enrollments_7d: rows.filter((r) => r.created_at >= since7).length, revenue_inr_7d: sum(rows.filter((r) => r.created_at >= since7)),
        payments_waiting_for_account: pending.count,
        new_leads_7d: leads7.count,
        lead_followups_due: leadsDue.count, school_followups_due: schoolsDue.count,
      };
    },
  },
  {
    name: "find_people",
    write: false,
    description: "Search students, leads and payments by name, phone (any part of the number) or email. Returns ids to use with other tools.",
    inputSchema: obj({ query: s("Name, phone digits or email (min 3 characters)") }, ["query"]),
    async run(db, { query }) {
      const q = clean(query, 80);
      need(q && q.length >= 3, "Search needs at least 3 characters.");
      const p = like(q);
      const [students, leads, purchases] = await Promise.all([
        db.from("profiles").select("id, full_name, grade, section, school_name, guardian_name, guardian_phone, created_at")
          .eq("role", "student").or(`full_name.ilike.${p},guardian_phone.ilike.${p},guardian_name.ilike.${p}`).limit(15),
        db.from("leads").select("id, student_name, parent_name, phone, grade, school_name, source, status, next_step, next_date, do_not_contact, student_id")
          .or(`student_name.ilike.${p},parent_name.ilike.${p},phone.ilike.${p}`).limit(15),
        db.from("purchases").select("id, reference, student_name, parent_name, email, phone, amount_paise, status, source, created_at, claimed_by")
          .or(`student_name.ilike.${p},parent_name.ilike.${p},phone.ilike.${p},email.ilike.${p}`).order("created_at", { ascending: false }).limit(15),
      ]);
      return { students: must(students), leads: must(leads), purchases: must(purchases) };
    },
  },
  {
    name: "list_purchases",
    write: false,
    description: "Enrollments (payments). status: pending = paid but not linked to a student account yet (needs action), claimed = unlocked, revoked = refunded.",
    inputSchema: obj({ status: { type: "string", enum: ["pending", "claimed", "revoked", "any"] }, days: n("Look back this many days (default 30, max 365)") }),
    async run(db, { status = "any", days } = {}) {
      let q = db.from("purchases").select("id, reference, student_name, parent_name, email, phone, amount_paise, status, source, created_at, claimed_at, claimed_by, suggested_student")
        .gte("created_at", daysAgo(int(days, 1, 365, 30))).order("created_at", { ascending: false }).limit(100);
      if (status !== "any") q = q.eq("status", status);
      return must(await q);
    },
  },
  {
    name: "list_followups",
    write: false,
    description: "Leads and outreach schools whose next follow-up date is today or overdue (IST), oldest first.",
    inputSchema: obj({ days_ahead: n("Also include the next N days (default 0, max 14)") }),
    async run(db, { days_ahead } = {}) {
      const until = istDay(new Date(Date.now() + int(days_ahead, 0, 14, 0) * 86400_000));
      const [leads, schools] = await Promise.all([
        db.from("leads").select("id, student_name, parent_name, phone, grade, school_name, status, next_step, next_date")
          .lte("next_date", until).eq("do_not_contact", false).order("next_date").limit(100),
        db.from("outreach_schools").select("id, name, area, contact, phone, status, after_status, next_step, next_date")
          .lte("next_date", until).order("next_date").limit(100),
      ]);
      return { until, leads: must(leads), schools: must(schools) };
    },
  },
  {
    name: "list_outreach_schools",
    write: false,
    description: "School sales pipeline (School outreach). Optional filter by status text, e.g. Meeting, Workshop confirmed.",
    inputSchema: obj({ status: s("Exact status to filter on (optional)") }),
    async run(db, { status } = {}) {
      let q = db.from("outreach_schools").select("id, name, area, contact, phone, status, after_status, calls, visits, next_step, next_date, notes, history, updated_at")
        .order("updated_at", { ascending: false }).limit(200);
      if (clean(status)) q = q.eq("status", clean(status));
      return must(await q);
    },
  },
  {
    name: "student_progress",
    write: false,
    description: "One student's learning: course access, lessons completed, quiz results, last activity. Needs the student id from find_people.",
    inputSchema: obj({ student_id: s("Student profile id (uuid)") }, ["student_id"]),
    async run(db, { student_id }) {
      need(uuid.test(student_id ?? ""), "student_id must be a uuid from find_people.");
      const [profile, access, lessons, quizzes, total] = await Promise.all([
        db.from("profiles").select("id, full_name, grade, section, school_name, created_at, is_test").eq("id", student_id).eq("role", "student").maybeSingle(),
        db.from("course_access").select("course_id, source, created_at").eq("student_id", student_id),
        db.from("lesson_progress").select("completed_at, updated_at").eq("student_id", student_id),
        db.from("quiz_attempts").select("score, total, passed, created_at, quizzes(title)").eq("student_id", student_id).order("created_at", { ascending: false }).limit(30),
        db.from("lessons").select("id", { count: "exact", head: true }),
      ]);
      const p = must(profile);
      need(p, "No student with that id.");
      const l = must(lessons) ?? [];
      return {
        student: p, access: must(access),
        lessons_started: l.length, lessons_completed: l.filter((x) => x.completed_at).length, lessons_in_course: total.count,
        last_active: l.map((x) => x.updated_at).sort().at(-1) ?? null,
        quiz_attempts: must(quizzes),
      };
    },
  },
  {
    name: "list_coupons",
    write: false,
    description: "Coupon codes with price, validity window and whether active.",
    inputSchema: obj(),
    async run(db) {
      return must(await db.from("coupons").select("code, price_inr, valid_from, valid_until, active, created_at").order("created_at", { ascending: false }).limit(100));
    },
  },
  {
    name: "recent_changes_by_claude",
    write: false,
    description: "The connector's own audit log: every tool call made through it, newest first.",
    inputSchema: obj({ limit: n("Rows (default 30, max 200)") }),
    async run(db, { limit } = {}) {
      return must(await db.from("mcp_audit").select("tool, args, ok, result, created_at").order("created_at", { ascending: false }).limit(int(limit, 1, 200, 30)));
    },
  },

  // ── Write (each one logged) ──
  {
    name: "log_lead_contact",
    write: true,
    description: "Log a call/WhatsApp/visit with a lead and update its status, next step and follow-up date (like Studio → Today → Log). The note is saved with a [Claude] prefix.",
    inputSchema: obj({
      lead_id: s("Lead id (uuid)"), channel: { type: "string", enum: ["call", "whatsapp", "visit", "other"] },
      note: s("What happened (max 990 chars)"), status: s("New status (optional)"), next_step: s("Next step (optional)"),
      next_date: s("Next follow-up date YYYY-MM-DD (optional)"), do_not_contact: { type: "boolean", description: "Set true only if the family asked not to be contacted" },
    }, ["lead_id", "channel"]),
    async run(db, a) {
      need(uuid.test(a.lead_id ?? ""), "lead_id must be a uuid.");
      need(!a.next_date || day.test(a.next_date), "next_date must be YYYY-MM-DD.");
      return must(await db.rpc("mcp_log_lead_contact", {
        p_lead: a.lead_id, p_channel: a.channel, p_note: clean(a.note, 990), p_status: clean(a.status, 300),
        p_next_step: clean(a.next_step, 300), p_next_date: a.next_date || null, p_do_not_contact: a.do_not_contact === true ? true : null,
      }));
    },
  },
  {
    name: "update_outreach_school",
    write: true,
    description: "Update a school in School outreach: log a call or visit (adds a dated history line) and/or change status, after_status, next step, next date or notes.",
    inputSchema: obj({
      school_id: s("Outreach school id (uuid)"), log: { type: "string", enum: ["call", "visit"], description: "Count a call or visit (optional)" },
      note: s("Note for the history line (optional)"), status: s("Not contacted, Called, Meeting, Date requested, Visited, Workshop confirmed, Workshop done, On hold, Later, Referral, Dropped"),
      after_status: s("Following up, Partner, Closed"), next_step: s("optional"), next_date: s("YYYY-MM-DD (optional)"), notes: s("Replaces the notes field (optional)"),
    }, ["school_id"]),
    async run(db, a) {
      need(uuid.test(a.school_id ?? ""), "school_id must be a uuid.");
      need(!a.next_date || day.test(a.next_date), "next_date must be YYYY-MM-DD.");
      const row = must(await db.from("outreach_schools").select("id, name, calls, visits, history").eq("id", a.school_id).maybeSingle());
      need(row, "No outreach school with that id.");
      const change = {};
      for (const [k, max] of [["status", 80], ["after_status", 80], ["next_step", 300], ["notes", 2000]]) if (clean(a[k], max)) change[k] = clean(a[k], max);
      if (a.next_date) change.next_date = a.next_date;
      if (a.log) {
        const when = new Date().toLocaleDateString("en-IN", { timeZone: "Asia/Kolkata", day: "numeric", month: "short" });
        const line = `${when}: ${a.log}${clean(a.note) ? ` – ${clean(a.note)}` : ""} (Claude)`;
        change.history = [line, row.history].filter(Boolean).join("\n").slice(0, 4000);
        change[a.log === "call" ? "calls" : "visits"] = row[a.log === "call" ? "calls" : "visits"] + 1;
      }
      need(Object.keys(change).length, "Nothing to change.");
      return must(await db.from("outreach_schools").update(change).eq("id", a.school_id).select("id, name, status, after_status, calls, visits, next_step, next_date").single());
    },
  },
  {
    name: "record_manual_payment",
    write: true,
    description: "Record a payment made outside the website (UPI, cash, school) and unlock the course. Unlocks at once if exactly one verified account matches the email/phone; otherwise it waits as 'pending' until the family signs in (or use assign_payment_to_student). Never use for website (Razorpay) payments; those record themselves. Confirm the amount and contact with Chirag first.",
    inputSchema: obj({
      phone: s("Parent's mobile, 10 digits or +91… (phone or email needed)"), email: s("Student's sign-in email"),
      student_name: s("optional"), parent_name: s("optional"), amount_inr: n("Amount paid in rupees"), reference: s("UPI ref / receipt no. (optional; stops double-recording)"),
    }, ["amount_inr"]),
    async run(db, a) {
      need(clean(a.phone) || clean(a.email), "Give the parent's phone or the student's email.");
      need(Number.isInteger(a.amount_inr) && a.amount_inr >= 1 && a.amount_inr <= 100000, "amount_inr must be ₹1–₹1,00,000.");
      need(!clean(a.reference) || !a.reference.trim().startsWith("pay_"), "pay_… references are website payments; they record themselves.");
      const status = must(await db.rpc("mcp_record_purchase", {
        p_email: clean(a.email, 200), p_phone: clean(a.phone, 20), p_student_name: clean(a.student_name, 80), p_parent_name: clean(a.parent_name, 80),
        p_amount_paise: a.amount_inr * 100, p_reference: clean(a.reference, 100),
      }));
      const text = { claimed: "Unlocked on the student's account.", pending: "Saved. It unlocks when the student signs in with that email or phone.",
        duplicate: "That reference was already recorded.", already_claimed: "Already recorded and unlocked.", already_revoked: "That reference was refunded earlier." };
      return { status, message: text[status] ?? status };
    },
  },
  {
    name: "assign_payment_to_student",
    write: true,
    description: "Unlock a pending payment on a specific student account (the paid-but-stuck case). Get purchase_id from list_purchases(status=pending) and student_id from find_people; check the names match before calling.",
    inputSchema: obj({ purchase_id: s("Pending purchase id (uuid)"), student_id: s("Student profile id (uuid)") }, ["purchase_id", "student_id"]),
    async run(db, { purchase_id, student_id }) {
      need(uuid.test(purchase_id ?? "") && uuid.test(student_id ?? ""), "Both ids must be uuids.");
      must(await db.rpc("mcp_assign_purchase", { p_purchase: purchase_id, p_student: student_id }));
      return { message: "Unlocked." };
    },
  },
  {
    name: "create_coupon",
    write: true,
    description: "Create a coupon: a code that sets the course price for a time window. Confirm code, price and dates with Chirag first.",
    inputSchema: obj({
      code: s("3–20 letters/digits, saved in capitals"), price_inr: n("Price with this coupon, ₹1–₹1,00,000"),
      valid_until: s("Last day it works, YYYY-MM-DD (IST, through 23:59)"), valid_from: s("First day, YYYY-MM-DD (default: now)"),
    }, ["code", "price_inr", "valid_until"]),
    async run(db, a) {
      const code = String(a.code ?? "").trim().toUpperCase();
      need(/^[A-Z0-9]{3,20}$/.test(code), "Code must be 3–20 letters or digits.");
      need(Number.isInteger(a.price_inr) && a.price_inr >= 1 && a.price_inr <= 100000, "price_inr must be ₹1–₹1,00,000.");
      need(day.test(a.valid_until ?? "") && (!a.valid_from || day.test(a.valid_from)), "Dates must be YYYY-MM-DD.");
      const row = {
        code, course_id: COURSE, price_inr: a.price_inr, created_by: null,
        valid_from: a.valid_from ? new Date(`${a.valid_from}T00:00:00+05:30`).toISOString() : new Date().toISOString(),
        valid_until: new Date(`${a.valid_until}T23:59:59+05:30`).toISOString(),
      };
      return must(await db.from("coupons").insert(row).select("code, price_inr, valid_from, valid_until, active").single());
    },
  },
  {
    name: "set_coupon_active",
    write: true,
    description: "Switch a coupon code on or off.",
    inputSchema: obj({ code: s("Coupon code"), active: { type: "boolean" } }, ["code", "active"]),
    async run(db, { code, active }) {
      need(typeof active === "boolean", "active must be true or false.");
      const rows = must(await db.from("coupons").update({ active }).eq("code", String(code ?? "").trim().toUpperCase()).select("code, active"));
      need(rows.length, "No coupon with that code.");
      return rows[0];
    },
  },
];

const byName = new Map(TOOLS.map((t) => [t.name, t]));
const listed = TOOLS.map(({ name, description, inputSchema, write }) => ({
  name, description, inputSchema, annotations: { readOnlyHint: !write, destructiveHint: false, idempotentHint: !write },
}));

// Personal data stays out of the audit log's args: keep ids, statuses and dates, mask the rest.
export function auditArgs(args = {}) {
  const keep = /(_id|^channel|^status|^after_status|^log|^days|^days_ahead|^limit|^active|^code|^price_inr|^amount_inr|^valid_|^next_date|^do_not_contact)$/;
  return Object.fromEntries(Object.entries(args).map(([k, v]) => [k, keep.test(k) ? v : "…"]));
}

const reply = (id, result) => ({ jsonrpc: "2.0", id, result });
const fail = (id, code, message) => ({ jsonrpc: "2.0", id: id ?? null, error: { code, message } });

// One JSON-RPC message → one reply (or null for a notification).
export async function handleMessage(msg, db) {
  if (!msg || msg.jsonrpc !== "2.0" || typeof msg.method !== "string") return fail(msg?.id, -32600, "Invalid request");
  const { id, method, params = {} } = msg;
  if (id === undefined) return null; // notifications (initialized, cancelled): nothing to send back
  switch (method) {
    case "initialize":
      return reply(id, {
        protocolVersion: PROTOCOL,
        capabilities: { tools: { listChanged: false } },
        serverInfo: { name: "beyond-tatva-lms", version: "1.0.0" },
        instructions: "Beyond Tatva LMS (learn.beyondtatva.in). Students are minors: share their details only with Chirag, never paste them elsewhere. "
          + "Before any write (payments, unlocks, coupons), state exactly what will change and get Chirag's yes. Dates are IST. Refunds, deletes and data exports are Studio-only.",
      });
    case "ping":
      return reply(id, {});
    case "tools/list":
      return reply(id, { tools: listed });
    case "tools/call": {
      const tool = byName.get(params.name);
      if (!tool) return fail(id, -32602, `Unknown tool: ${params.name}`);
      const args = params.arguments && typeof params.arguments === "object" ? params.arguments : {};
      let out, ok = true;
      try {
        out = await tool.run(db, args);
      } catch (e) {
        ok = false;
        out = e instanceof ToolError ? e.message : "Something went wrong on the server.";
        if (!(e instanceof ToolError)) console.error("mcp tool failed", params.name, e?.message);
      }
      const text = typeof out === "string" ? out : JSON.stringify(out, null, 1);
      await db.from("mcp_audit").insert({ tool: tool.name, args: auditArgs(args), ok, result: ok ? (tool.write ? text.slice(0, 500) : null) : text.slice(0, 500) })
        .then(({ error }) => error && console.error("mcp audit failed", error.message), () => {});
      return reply(id, { content: [{ type: "text", text }], isError: !ok });
    }
    default:
      return fail(id, -32601, `Method not found: ${method}`);
  }
}

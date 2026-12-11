// WhatsApp automations through AiSensy (API campaigns). The queue lives in Supabase (message_queue, migration
// 20261116000001); this file only sends. Each automation rule names an AiSensy "API campaign" that holds a
// Meta-approved template; templateParams fill its {{1}}, {{2}}.
// Docs: POST https://backend.aisensy.com/campaign/t1/api/v2 { apiKey, campaignName, destination, userName, templateParams }

import { trackServer } from "./track.js";

export const AISENSY_URL = "https://backend.aisensy.com/campaign/t1/api/v2";
const PER_RUN = 100; // sender runs every 5 minutes → up to 1,200 messages an hour

// Messages go out 9:00–20:59 IST only; anything queued at night waits for the morning run.
export function inSendWindow(now = new Date()) {
  const h = (now.getUTCHours() * 60 + now.getUTCMinutes() + 330) % 1440;
  return h >= 9 * 60 && h < 21 * 60;
}

// '+919876543210' → '919876543210' (AiSensy wants country code, no plus).
export const aisensyDestination = (phone) => String(phone ?? "").replace(/[^0-9]/g, "");

export function aisensyBody(msg, apiKey) {
  return {
    apiKey,
    campaignName: msg.campaign,
    destination: aisensyDestination(msg.phone),
    userName: String(msg.name || "Parent").slice(0, 60),
    templateParams: (Array.isArray(msg.params) ? msg.params : []).map((p) => String(p ?? "").slice(0, 200)),
    source: "lms",
    // AiSensy creates/updates the contact from these, so every LMS lead lands in AiSensy with its school and stage.
    tags: (Array.isArray(msg.tags) ? msg.tags : []).map((t) => String(t).slice(0, 50)).slice(0, 10),
    attributes: Object.fromEntries(Object.entries(msg.attributes ?? {}).map(([k, v]) => [k, String(v ?? "").slice(0, 100)])),
    ...(msg.media_url?.startsWith("https://") ? { media: { url: msg.media_url, filename: msg.media_url.split("/").pop().split("?")[0] || "media" } } : {}),
  };
}

export async function sendAisensy(msg, { apiKey = process.env.AISENSY_API_KEY, fetchImpl = fetch } = {}) {
  if (!apiKey) return { ok: false, error: "AISENSY_API_KEY is not set" };
  if (!msg.campaign) return { ok: false, error: "No AiSensy campaign name on this automation" };
  try {
    const res = await fetchImpl(AISENSY_URL, {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify(aisensyBody(msg, apiKey)),
      signal: AbortSignal.timeout(10_000),
    });
    const text = await res.text();
    const reply = text.replaceAll(apiKey, "[redacted]").slice(0, 200);
    if (res.ok) return { ok: true, reply };
    let reason = text;
    try {
      const j = JSON.parse(text);
      reason = j.message || j.errorMessage || j.error || text;
    } catch {}
    return { ok: false, error: `AiSensy ${res.status}: ${String(reason).replaceAll(apiKey, "[redacted]").slice(0, 200)}`, reply };
  } catch (e) {
    return { ok: false, error: `AiSensy not reachable: ${e.message}`.slice(0, 200) };
  }
}

// AiSensy refuses API campaigns to opted-out contacts ("API Campaign Opt-out" switch). Its wording varies.
export const isOptOutError = (e) => /opt(ed)?[\s_-]*out|unsubscrib/i.test(String(e ?? ""));

// One sender run: claim a batch, send each, record the result. db = service-role client.
// Analytics for every WhatsApp message: rule + AiSensy campaign only (never the phone or name). Not a person in
// PostHog ($process_person_profile false). New templates and rules show up in Studio → Live tracking by themselves.
const waEvent = (track, outcome, msg, error) => track(`whatsapp_${outcome}`, `whatsapp:${msg.rule_key || "manual"}`, {
  rule_key: msg.rule_key || "manual", campaign: msg.campaign || null, error: error ? String(error).slice(0, 120) : null, $process_person_profile: false,
});

// Errors the database caught and stored instead of throwing (the v3 engine must not stop older rules sending).
// The API route reports them to Sentry, so a broken engine can never fail silently again.
async function engineErrors(db, errors) {
  try {
    const { data } = await db.from("wa_settings").select("last_tick_error").maybeSingle();
    if (data?.last_tick_error) errors.push(`wa_v3_tick: ${data.last_tick_error}`);
  } catch {
    // Reading the error must never stop the sender.
  }
  return errors;
}

export async function runAutomations(db, { now = new Date(), force = false, send = sendAisensy, track = trackServer } = {}) {
  const minuteIST = (now.getUTCHours() * 60 + now.getUTCMinutes() + 330) % 1440;
  if (!force && (minuteIST < 480 || minuteIST >= 1260)) {
    // Quiet hours: send nothing, but still turn tonight's events into queued messages (they go out from 8:00),
    // so the why-log and Studio counts are up to date.
    const { error: nightError } = await db.rpc("automation_custom_tick");
    if (nightError) console.error("automation_custom_tick failed", nightError.message);
    const errors = await engineErrors(db, nightError ? [`automation_custom_tick: ${nightError.message}`] : []);
    return { waiting: true, sent: 0, failed: 0, ...(errors.length ? { errors } : {}) };
  }
  if (!process.env.AISENSY_API_KEY && send === sendAisensy) return { off: true, sent: 0, failed: 0 };
  // Queue the time-based course messages that are due now (m0 nudges, weekly modules, reports…). A failure here
  // must not stop the sending of messages already queued.
  const { error: tickError } = await db.rpc("automation_tick");
  if (tickError) console.error("automation_tick failed", tickError.message);
  // Rules built in Studio (custom triggers, delays, audiences).
  const { error: customError } = await db.rpc("automation_custom_tick");
  if (customError) console.error("automation_custom_tick failed", customError.message);
  const errors = await engineErrors(db, [
    ...(tickError ? [`automation_tick: ${tickError.message}`] : []),
    ...(customError ? [`automation_custom_tick: ${customError.message}`] : []),
  ]);
  const { data: batch, error } = await db.rpc("automation_claim", { p_limit: PER_RUN });
  if (error) throw new Error(error.message);
  let sent = 0, failed = 0;
  for (const msg of batch ?? []) {
    const { data: dispatch, error: guardError } = await db.rpc("wa_dispatch", { p_id: msg.id });
    if (guardError) throw new Error("Could not verify sending permissions");
    if (!dispatch?.phone) continue;
    // Send exactly what the database decided at dispatch time: it may have switched the report (0% → 95%) or
    // re-filled values after the claim. The claimed copy is only a fallback for a database without migration
    // 20261217000001 (wa_dispatch then returns phone + test only).
    const decided = "params" in dispatch
      ? { rule_key: dispatch.rule_key ?? msg.rule_key, campaign: dispatch.campaign, params: dispatch.params, media_url: dispatch.media_url ?? null }
      : {};
    const base = { ...msg, ...decided, phone: dispatch.phone };
    const outbound = dispatch.test ? { ...base, name: "Studio test", tags: [], attributes: {} } : base;
    const r = await send(outbound);
    if (!dispatch.test && !r.ok && isOptOutError(r.error)) {
      // The parent opted out in AiSensy (STOP etc.): record it and mark them Do not contact. Not a failure.
      const { error: optoutError } = await db.rpc("wa_complete", { p_id: msg.id, p_ok: false, p_error: "Opted out on WhatsApp", p_reply: r.reply ?? null, p_optout: true });
      if (optoutError) throw new Error("Could not record the opt-out");
      await waEvent(track, "opted_out", outbound);
      continue;
    }
    const { error: recordError } = await db.rpc("wa_complete", { p_id: msg.id, p_ok: r.ok, p_error: r.ok ? null : r.error, p_reply: r.reply ?? null, p_optout: false });
    if (recordError) throw new Error("Could not record the message outcome");
    await waEvent(track, r.ok ? "sent" : "failed", outbound, r.ok ? null : r.error);
    if (r.ok) sent++;
    else {
      failed++;
      console.warn("automation send failed", outbound.rule_key, r.error);
    }
  }
  return { sent, failed, ...(errors.length ? { errors } : {}) };
}

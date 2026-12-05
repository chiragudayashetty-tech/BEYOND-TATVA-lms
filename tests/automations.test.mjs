import { test } from "node:test";
import assert from "node:assert/strict";
import { isOptOutError, aisensyBody, aisensyDestination, inSendWindow, runAutomations, sendAisensy } from "../src/lib/automations.js";

test("send window is 9:00–20:59 IST", () => {
  assert.equal(inSendWindow(new Date("2026-11-16T03:29:00Z")), false); // 08:59 IST
  assert.equal(inSendWindow(new Date("2026-11-16T03:30:00Z")), true);  // 09:00 IST
  assert.equal(inSendWindow(new Date("2026-11-16T15:29:00Z")), true);  // 20:59 IST
  assert.equal(inSendWindow(new Date("2026-11-16T15:30:00Z")), false); // 21:00 IST
});

test("AiSensy body", () => {
  assert.equal(aisensyDestination("+919845012345"), "919845012345");
  const b = aisensyBody({ campaign: "lms_welcome", phone: "+919845012345", name: "", params: ["Meena", 5] }, "k");
  assert.deepEqual(b, { apiKey: "k", campaignName: "lms_welcome", destination: "919845012345", userName: "Parent", templateParams: ["Meena", "5"], source: "lms", tags: [], attributes: {} });
});

test("send reports AiSensy errors and missing key", async () => {
  const msg = { campaign: "c", phone: "+919845012345", params: [] };
  assert.equal((await sendAisensy(msg, { apiKey: "" })).ok, false);
  const bad = async () => new Response(JSON.stringify({ message: "Campaign not live" }), { status: 400 });
  assert.match((await sendAisensy(msg, { apiKey: "k", fetchImpl: bad })).error, /Campaign not live/);
  const good = async () => new Response("{}", { status: 200 });
  assert.equal((await sendAisensy(msg, { apiKey: "k", fetchImpl: good })).ok, true);
});

test("run claims, sends and records each result", async () => {
  const calls = [];
  const db = { rpc: async (fn, args) => { calls.push([fn, args]); return fn === "wa_dispatch" ? { data: { phone: "+919000000000" } } : fn === "automation_claim" ? { data: [{ id: "a" }, { id: "b" }] } : { data: "ok" }; } };
  const r = await runAutomations(db, { force: true, send: async (m) => ({ ok: m.id === "a", error: "x" }) });
  assert.deepEqual(r, { sent: 1, failed: 1 });
  assert.equal(calls[0][0], "automation_tick"); // due course messages are queued first
  assert.deepEqual(calls.filter((c) => c[0] === "wa_complete").map((c) => c[1].p_ok), [true, false]);
  calls.length = 0;
  assert.deepEqual(await runAutomations(db, { now: new Date("2026-11-16T20:00:00Z") }), { waiting: true, sent: 0, failed: 0 });
  assert.deepEqual(calls.map((c) => c[0]), ["automation_custom_tick"]); // night: queue only, never claim or send
});

test("AiSensy body carries contact tags, attributes and media", () => {
  const b = aisensyBody({ campaign: "A1_kn", phone: "+919845012345", name: "Lata", params: [], tags: ["SRVK", "Lead"], attributes: { grade: 9 }, media_url: "https://x.in/v/w.mp4?x=1" }, "k");
  assert.deepEqual(b.tags, ["SRVK", "Lead"]);
  assert.deepEqual(b.attributes, { grade: "9" });
  assert.deepEqual(b.media, { url: "https://x.in/v/w.mp4?x=1", filename: "w.mp4" });
});

test("AiSensy opt-out refusals are recognised and recorded, not counted as failed", async () => {
  assert.equal(isOptOutError("AiSensy 400: User has opted-out of API campaigns"), true);
  assert.equal(isOptOutError("AiSensy 406: Campaign is Not Live"), false);
  const calls = [];
  const db = { rpc: async (fn, a) => { calls.push(fn); return fn === "wa_dispatch" ? { data: { phone: "+919000000000" } } : fn === "automation_claim" ? { data: [{ id: "x" }] } : { data: "ok" }; } };
  const r = await runAutomations(db, { force: true, send: async () => ({ ok: false, error: "Contact opted out" }) });
  assert.deepEqual(r, { sent: 0, failed: 0 });
  assert.deepEqual(calls, ["automation_tick", "automation_custom_tick", "automation_claim", "wa_dispatch", "wa_complete"]);
});

test("each WhatsApp outcome becomes one analytics event, without the phone or name", async () => {
  const events = [];
  const msgs = [{ id: "a", rule_key: "welcome", campaign: "Welcome_kn", phone: "919845012345", name: "Lata" },
    { id: "b", rule_key: null, campaign: "A1_kn", phone: "919845012346" }, { id: "c", rule_key: "nudge", campaign: "Nudge" }];
  const db = { rpc: async (fn) => (fn === "wa_dispatch" ? { data: { phone: "+919000000000" } } : fn === "automation_claim" ? { data: msgs } : { data: "ok" }) };
  const send = async (m) => (m.id === "a" ? { ok: true } : m.id === "b" ? { ok: false, error: "Campaign not live" } : { ok: false, error: "User opted out" });
  await runAutomations(db, { force: true, send, track: async (...a) => events.push(a) });
  assert.deepEqual(events.map((e) => [e[0], e[1], e[2].campaign]), [
    ["whatsapp_sent", "whatsapp:welcome", "Welcome_kn"], ["whatsapp_failed", "whatsapp:manual", "A1_kn"], ["whatsapp_opted_out", "whatsapp:nudge", "Nudge"]]);
  assert.ok(!JSON.stringify(events).includes("9198450") && !JSON.stringify(events).includes("Lata"));
  assert.equal(events[0][2].$process_person_profile, false);
});

test("test mode routes only to the test number and never opts the real family out", async () => {
  const calls = [];
  const db = { rpc: async (fn, args) => {
    calls.push([fn, args]);
    if (fn === "automation_claim") return { data: [{ id:"row",phone:"+919123456789",tags:["School"] }] };
    if (fn === "wa_dispatch") return { data: {test:true,phone:"+919000000000"} };
    return { data:"ok" };
  }};
  const result = await runAutomations(db,{force:true,send:async msg=>{
    assert.equal(msg.phone,"+919000000000"); assert.deepEqual(msg.tags,[]);
    return {ok:false,error:"opted out"};
  }});
  assert.equal(result.failed,1);
  assert.equal(calls.find(([fn])=>fn==="wa_complete")[1].p_optout,false);
});

test("a failed dispatch check prevents any provider call", async () => {
  let sends = 0;
  const db = {rpc:async fn => fn === "automation_claim" ? {data:[{id:"x"}]} : fn === "wa_dispatch" ? {error:{message:"unavailable"}} : {data:null}};
  await assert.rejects(runAutomations(db,{force:true,send:async()=>{sends++;return {ok:true};}}),/verify sending permissions/);
  assert.equal(sends,0);
});

test("provider reply is bounded and cannot echo the API key", async () => {
  const result = await sendAisensy({campaign:"test"},{apiKey:"private-key",fetchImpl:async()=>new Response("private-key "+"x".repeat(300))});
  assert.equal(result.reply.length,200);
  assert.ok(!result.reply.includes("private-key"));
});

test("a stored v3 engine error is returned so the route reports it to Sentry", async () => {
  const db = {
    rpc: async (fn) => (fn === "automation_claim" ? { data: [] } : { data: 1 }),
    from: () => ({ select: () => ({ maybeSingle: async () => ({ data: { last_tick_error: "UPDATE requires a WHERE clause" } }) }) }),
  };
  const r = await runAutomations(db, { now: new Date("2026-12-05T20:00:00Z") });
  assert.deepEqual(r.errors, ["wa_v3_tick: UPDATE requires a WHERE clause"]);
});

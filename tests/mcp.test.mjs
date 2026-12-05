import { test } from "node:test";
import assert from "node:assert/strict";
import { TOOLS, auditArgs, handleMessage, mcpTokenValid } from "../src/lib/mcp.js";

// A tiny stand-in for the Supabase client: records calls, answers with `answer`.
function fakeDb(answer = { data: [], error: null }) {
  const calls = [];
  const chain = new Proxy({}, {
    get(_, prop) {
      if (prop === "then") return (ok, bad) => Promise.resolve(typeof answer === "function" ? answer(calls) : answer).then(ok, bad);
      return (...args) => { calls.push([prop, ...args]); return chain; };
    },
  });
  return { calls, from: (t) => { calls.push(["from", t]); return chain; }, rpc: (f, a) => { calls.push(["rpc", f, a]); return chain; } };
}

const secret = "x".repeat(40);
test("token: exact match only, short or empty secret turns the connector off", () => {
  assert.equal(mcpTokenValid(secret, secret), true);
  assert.equal(mcpTokenValid(secret + "y", secret), false);
  assert.equal(mcpTokenValid(null, secret), false);
  assert.equal(mcpTokenValid("short", "short"), false);
  assert.equal(mcpTokenValid("", ""), false);
});

test("initialize, tools/list, notifications and unknown methods", async () => {
  const db = fakeDb();
  const init = await handleMessage({ jsonrpc: "2.0", id: 1, method: "initialize", params: {} }, db);
  assert.equal(init.result.serverInfo.name, "beyond-tatva-lms");
  const list = await handleMessage({ jsonrpc: "2.0", id: 2, method: "tools/list" }, db);
  assert.equal(list.result.tools.length, TOOLS.length);
  assert.ok(list.result.tools.every((t) => t.inputSchema.type === "object" && !("run" in t)));
  assert.equal(await handleMessage({ jsonrpc: "2.0", method: "notifications/initialized" }, db), null);
  assert.equal((await handleMessage({ jsonrpc: "2.0", id: 3, method: "nope" }, db)).error.code, -32601);
  assert.equal((await handleMessage({ id: 4 }, db)).error.code, -32600);
});

test("no refund, delete or export tools exist", () => {
  assert.ok(TOOLS.every((t) => !/refund|delete|export|password/.test(t.name)));
});

test("bad input is a tool error, nothing is written except the audit row", async () => {
  const db = fakeDb();
  const r = await handleMessage({ jsonrpc: "2.0", id: 1, method: "tools/call", params: { name: "assign_payment_to_student", arguments: { purchase_id: "x", student_id: "y" } } }, db);
  assert.equal(r.result.isError, true);
  assert.match(r.result.content[0].text, /uuid/);
  assert.ok(!db.calls.some(([k]) => k === "rpc"));
  assert.deepEqual(db.calls.filter(([k]) => k === "from").map(([, t]) => t), ["mcp_audit"]);
});

test("manual payment refuses website references and calls the service-only function", async () => {
  let db = fakeDb();
  let r = await handleMessage({ jsonrpc: "2.0", id: 1, method: "tools/call", params: { name: "record_manual_payment", arguments: { phone: "9876543210", amount_inr: 499, reference: "pay_abc" } } }, db);
  assert.equal(r.result.isError, true);
  db = fakeDb({ data: "pending", error: null });
  r = await handleMessage({ jsonrpc: "2.0", id: 2, method: "tools/call", params: { name: "record_manual_payment", arguments: { phone: "9876543210", amount_inr: 499 } } }, db);
  assert.equal(r.result.isError, false);
  const rpc = db.calls.find(([k]) => k === "rpc");
  assert.equal(rpc[1], "mcp_record_purchase");
  assert.equal(rpc[2].p_amount_paise, 49900);
});

test("audit log keeps ids and statuses, masks names, phones and notes", () => {
  assert.deepEqual(auditArgs({ lead_id: "a", channel: "call", note: "Mother said yes", phone: "98", student_name: "Asha", next_date: "2026-12-10", amount_inr: 499 }),
    { lead_id: "a", channel: "call", note: "…", phone: "…", student_name: "…", next_date: "2026-12-10", amount_inr: 499 });
});

test("search strips characters that would change the filter", async () => {
  const db = fakeDb({ data: [], error: null });
  await handleMessage({ jsonrpc: "2.0", id: 1, method: "tools/call", params: { name: "find_people", arguments: { query: "asha),role.eq.admin" } } }, db);
  const or = db.calls.find(([k]) => k === "or");
  assert.ok(!/[(),]/.test(or[1].split(",")[0].replace("full_name.ilike.", "")));
});

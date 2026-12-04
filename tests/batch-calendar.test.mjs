import test from "node:test";
import assert from "node:assert/strict";
import { batchCalendar } from "../src/lib/batch-calendar.js";

const mods = [
  { id: "a", title: "M1", week: 1, week1: 1, release: "2026-11-01T00:00:00Z", lessons: [1] },
  { id: "b", title: "M2", week: 2, week1: 3, release: "2026-11-01T00:00:00Z", lessons: [] },
  { id: "z", title: "M0", week: null, release: "2026-10-01T00:00:00Z", lessons: [1] },
];

test("school batch: weekly dates, empty module opening this week is flagged", () => {
  const [r] = batchCalendar(mods, null, [{ name: "SVVN", batch_start: "2026-11-29T04:30:00Z", students: "5" }], Date.parse("2026-12-03T00:00:00Z"));
  assert.equal(r.modules.length, 2);
  assert.equal(r.modules[1].at, "2026-12-06T04:30:00.000Z");
  assert.equal(r.next.id, "b");
  assert.equal(r.alert, true);
});

test("batch 1 uses batch1_week; school without start is skipped", () => {
  const rows = batchCalendar(mods, "2026-11-15T04:30:00Z", [{ name: "X", batch_start: null }], Date.parse("2026-11-16T00:00:00Z"));
  assert.equal(rows.length, 1);
  assert.equal(rows[0].modules[1].at, "2026-11-29T04:30:00.000Z");
  assert.equal(rows[0].alert, false);
});

test("school module order override moves a module", () => {
  const [r] = batchCalendar(mods, null, [{ name: "D", batch_start: "2026-12-06T04:30:00Z", students: 1, module_weeks: { a: 2, b: 1 } }], Date.parse("2026-12-01T00:00:00Z"));
  assert.equal(r.modules[0].id, "b");
  assert.equal(r.modules[1].at, "2026-12-13T04:30:00.000Z");
});

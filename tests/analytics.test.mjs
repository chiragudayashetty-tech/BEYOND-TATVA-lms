import { test } from "node:test";
import assert from "node:assert/strict";
import { conversionPercent, curvePct, funnelStages, moduleCsvRows, nudgeList, pct, stopDays } from "../src/lib/analytics.js";

test("funnel conversions are step to step and safe with an empty prior step", () => {
  assert.equal(conversionPercent(0, 2), null);
  const funnel = funnelStages({ signed_up: 2, started: 2, finished: 1, attempted_quiz: 0, passed_quiz: 0, opened_pdf: 0, bought: 1 });
  assert.deepEqual(funnel.map(({ count, conversion, ofSignups }) => [count, conversion, ofSignups]),
    [[2, null, 100], [2, 100, 100], [1, 50, 50], [0, 0, 0], [0, null, 0], [0, null, 0], [1, null, 50]]);
});

test("funnel with no sign-ups gives no percentages instead of dividing by zero", () => {
  const stages = funnelStages({});
  assert.equal(stages.length, 7);
  assert.ok(stages.every((s) => s.count === 0 && s.ofSignups === null));
});

test("nudge list: idle starters and never-started, not finishers or recent learners", () => {
  const now = Date.parse("2026-11-15T00:00:00Z");
  const old = "2026-11-01T00:00:00Z", recent = "2026-11-14T00:00:00Z";
  const list = nudgeList([
    { student_id: "a", signed_up_at: old, lessons_started: 1, lessons_completed: 0, lessons_total: 3, last_active: "2026-11-02" },
    { student_id: "b", signed_up_at: old, lessons_started: 1, lessons_completed: 0, lessons_total: 3, last_active: "2026-11-13" },
    { student_id: "c", signed_up_at: old, lessons_started: 0, lessons_completed: 0, lessons_total: 3, last_active: null },
    { student_id: "d", signed_up_at: recent, lessons_started: 0, lessons_completed: 0, lessons_total: 3, last_active: null },
    { student_id: "e", signed_up_at: old, lessons_started: 3, lessons_completed: 3, lessons_total: 3, last_active: "2026-11-02" },
  ], now);
  assert.deepEqual(list.map((x) => [x.student_id, x.reason]), [["c", "Never started"], ["a", "Stopped watching"]]);
});

test("percentages and the drop-off curve never divide by zero", () => {
  assert.equal(pct(1, 3), 33);
  assert.equal(pct(1, 0), null);
  assert.deepEqual(curvePct([3, 2, 0], 4), [75, 50, 0]);
  assert.deepEqual(curvePct([0, 0], 0), [0, 0]);
});

test("stopped-after days: only the offered choices, else 7", () => {
  assert.equal(stopDays("14"), 14);
  assert.equal(stopDays("5"), 7);
  assert.equal(stopDays(undefined), 7);
});

test("module CSV: one row per student, a column per assignment and PDF", () => {
  const report = {
    assignments: [{ id: "a1", title: "Poster", max_marks: 10 }],
    pdfs: [{ id: "p1", title: "Notes" }],
    students: [
      { name: "Asha", school: "SVVN", grade: 9, status: "finished", lessons_done: 2, lessons_total: 2, avg_pct: 100,
        last_at: "2026-11-20T05:00:00Z", quiz: { tries: 2, best: 100, avg: 75, passed: true },
        assignments: [{ id: "a1", status: "graded", marks: 8 }], pdfs: [{ id: "p1", opens: 3 }] },
      { name: "Bindu", status: "stopped", lessons_done: 0, lessons_total: 2, avg_pct: 15, at_lesson: { title: "L1", pct: 30 },
        quiz: { tries: 0 }, assignments: [], pdfs: [] },
    ],
  };
  const rows = moduleCsvRows(report);
  assert.deepEqual(rows[0].slice(-2), ["Assignment: Poster", "PDF opens: Notes"]);
  assert.deepEqual(rows[1].slice(3, 6), ["Finished", "2/2", 100]);
  assert.deepEqual(rows[1].slice(-2), ["Marked 8/10", 3]);
  assert.deepEqual(rows[2].slice(3, 7), ["Stopped", "0/2", 15, "L1 (30%)"]);
  assert.deepEqual(rows[2].slice(-2), ["Not handed in", 0]);
});

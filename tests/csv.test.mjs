import { test } from "node:test";
import assert from "node:assert/strict";
import { csvCell, toCsv } from "../src/lib/csv.js";

test("CSV cells are quoted and spreadsheet formulas are neutralised", () => {
  assert.equal(csvCell('=HYPERLINK("x")'), '"\'=HYPERLINK(""x"")"');
  assert.equal(csvCell("@SUM(A1)"), '"\'@SUM(A1)"');
  assert.equal(csvCell("-1+1"), '"\'-1+1"');
  assert.equal(csvCell("\tcmd"), '"\'\tcmd"');
});

test("phone numbers and plain numbers stay as they are", () => {
  assert.equal(csvCell("+919845012345"), '"+919845012345"');
  assert.equal(csvCell("-5"), '"-5"');
  assert.equal(csvCell(null), '""');
  assert.equal(toCsv([["a", 1], ["b", 2]]), '"a","1"\r\n"b","2"');
});

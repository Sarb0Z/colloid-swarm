// The CSV files the owner opens in a spreadsheet: quoted where needed, readable by Excel, and with no cell a
// spreadsheet would run as a formula (OWASP, CSV Injection).
import { test } from "node:test";
import assert from "node:assert/strict";
import { parseCsv, toCsv } from "../skills/seo-supervisor/scripts/lib/csv.mjs";

test("toCsv: quotes, a BOM for Excel, and no formulas from page text", () => {
  const out = toCsv([
    ["page", "title", "clicks"],
    ["/a/", 'Plumbing, "fast" and\nlocal', 12],
    ["/b/", '=HYPERLINK("http://evil.example","click")', 0],
    ["/c/", "+1 555", null],
    ["/d/", "-sale", undefined],
    ["/e/", "@SUM(1)", 3],
    ["/f/", "\tTabbed", 1],
  ]);
  assert.ok(out.startsWith("﻿"), "Excel reads UTF-8 only with the BOM");
  const rows = parseCsv(out);
  assert.equal(rows[0].title, 'Plumbing, "fast" and\nlocal');
  assert.equal(rows[0].clicks, "12");
  assert.equal(rows[1].title, '\'=HYPERLINK("http://evil.example","click")');
  assert.equal(rows[2].title, "'+1 555");
  assert.equal(rows[2].clicks, "");
  assert.equal(rows[3].title, "'-sale");
  assert.equal(rows[4].title, "'@SUM(1)");
  assert.equal(rows[5].title, "'\tTabbed");
  assert.ok(out.endsWith("\n"));
});

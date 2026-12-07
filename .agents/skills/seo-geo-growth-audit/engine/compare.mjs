#!/usr/bin/env node
// @ts-check
// The site beside a rival, on numbers both crawls measured the same way. The rival is crawled first, with the owner's
// yes for competitors and --polite (it isn't their site). Reads two crawl files; contacts nothing.
import { mkdirSync, readFileSync, writeFileSync } from "node:fs";
import { dirname, resolve } from "node:path";
import { isMain } from "./lib/is-main.mjs";
import { parseArgs } from "./lib/args.mjs";
import { Fail, runMain } from "./lib/cli.mjs";

const USAGE = `Usage: node compare.mjs --crawl seo-audit/seo-crawl.json --rival seo-audit/rival/seo-crawl.json [--out seo-audit/compare.json]`;
const arr = v => (Array.isArray(v) ? v : []);
const median = a => {
  const s = a.filter(Number.isFinite).sort((x, y) => x - y);
  return s.length ? s[Math.floor((s.length - 1) / 2)] : null;
};
const pct = (n, d) => (d ? Math.round((100 * n) / d) : null);

/** The rows both crawls can answer, as { label, you, them, better: "more" | "less" }. @param {any} c a crawl file */
export function measures(c) {
  const pages = arr(c.pages).filter(p => p.status === 200 && !p.noindex);
  const n = pages.length;
  return {
    pages: n,
    described: pct(pages.filter(p => p.description).length, n),
    h1: pct(pages.filter(p => p.h1Text).length, n),
    words: median(pages.map(p => Number(p.mainWords ?? p.words))),
    schema: pct(pages.filter(p => arr(p.schema).length || arr(p.schemaOther).length).length, n),
    aiBlocked: arr(c.aiBots).filter(b => /^blocked/.test(String(b.robots))).length,
    serious: arr(c.findings).filter(f => ["blocker", "high"].includes(f.severity)).length,
  };
}
const ROWS = [
  ["pages", "Pages that can be indexed", null],
  ["described", "Pages with a meta description (%)", "more"],
  ["h1", "Pages with an H1 (%)", "more"],
  ["words", "Words on a typical page", null],
  ["schema", "Pages with structured data (%)", "more"],
  ["aiBlocked", "AI crawlers robots.txt keeps out", null],
  ["serious", "Blocker and high findings the crawl found", "less"],
];

/** @param {any} you @param {any} rival two crawl files */
export function compareCrawls(you, rival) {
  const a = measures(you),
    b = measures(rival);
  let host = "the rival";
  try {
    host = new URL(rival.siteOrigin || rival.startUrl).host;
  } catch {}
  return {
    rival: host,
    rows: ROWS.filter(([k]) => a[k] != null && b[k] != null).map(([k, label, better]) => ({
      label,
      you: a[k],
      them: b[k],
      ...(better ? { better } : {}),
    })),
  };
}

const main = argv => {
  const o = parseArgs(argv, { flags: ["crawl", "rival", "out"], positionals: 0, usage: USAGE });
  if (typeof o.crawl !== "string" || typeof o.rival !== "string") throw new Fail(USAGE);
  const read = f => {
    const j = JSON.parse(readFileSync(resolve(f), "utf8"));
    if (j.tool !== "seo-supervisor-crawler") throw new Fail(`compare: ${f} isn't a crawl file.`);
    return j;
  };
  const out = resolve(typeof o.out === "string" ? o.out : "seo-audit/compare.json");
  mkdirSync(dirname(out), { recursive: true });
  writeFileSync(
    out,
    JSON.stringify({ source: "compare", compare: compareCrawls(read(o.crawl), read(o.rival)) }, null, 2),
  );
  console.log(`compare: wrote ${out}`);
};

if (isMain(import.meta.url)) await runMain(() => main(process.argv.slice(2)));

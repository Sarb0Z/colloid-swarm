// @ts-check
// The profile kept as data in seo-audit/settings.json: the crawler and the content scan read its banned and
// unconfirmed claims, slash style and brand when the command line leaves them out.
import { test } from "node:test";
import assert from "node:assert/strict";
import { mkdirSync, readFileSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { serve } from "./serve.mjs";
import { SCRIPTS, node, tmp } from "./helpers.mjs";
import { profileArgs } from "../skills/seo-supervisor/scripts/lib/args.mjs";

const PAGE = `<!doctype html><html lang="en"><head><meta charset="utf-8"><title>Plumbers in Leeds | Acme</title>
<meta name="description" content="Plumbers in Leeds."></head><body><main><h1>Plumbers in Leeds</h1>
<p>Award-winning plumbers since 1990, open 24/7 (always) for every kind of leak, boiler and radiator job.</p>
</main></body></html>`;

test("settings.json's profile fills the flags a command leaves out, phrases matched as written", () => {
  const dir = tmp();
  writeFileSync(
    join(dir, "settings.json"),
    JSON.stringify({
      profile: {
        banned: ["award-winning", "24/7 (always)"],
        verify: "since \\d{4}",
        trailingSlash: "always",
        brand: "Acme",
      },
    }),
  );
  const p = profileArgs(dir);
  assert.equal(p.banned, "award-winning|24/7 \\(always\\)");
  assert.ok(new RegExp(p.banned, "i").test("open 24/7 (always)") && !new RegExp(p.banned, "i").test("24/7 always"));
  assert.equal(p.verify, "since \\d{4}", "a string stays a regular expression");
  assert.deepEqual([p["trailing-slash"], p.brand], ["always", "Acme"]);
  assert.deepEqual(profileArgs(tmp()), {}, "no settings file");
  writeFileSync(join(dir, "settings.json"), "{ not json");
  assert.deepEqual(profileArgs(dir), {}, "an unreadable one is ignored");
});

test("the crawler reads the profile beside its output, says so in a note, and a flag on the command line wins", async () => {
  const site = tmp();
  writeFileSync(join(site, "index.html"), PAGE);
  writeFileSync(join(site, "robots.txt"), "User-agent: *\nAllow: /\n");
  const server = await serve(site);
  try {
    const crawl = async extra => {
      const outDir = tmp();
      mkdirSync(outDir, { recursive: true });
      writeFileSync(join(outDir, "settings.json"), JSON.stringify({ profile: { banned: ["award-winning"] } }));
      await node([join(SCRIPTS, "seo-crawl.mjs"), "--url", server.url, "--out", join(outDir, "c.json"), ...extra]);
      return JSON.parse(readFileSync(join(outDir, "c.json"), "utf8"));
    };
    const fromFile = await crawl([]);
    const banned = fromFile.findings.find(f => f.check === "banned-claim");
    assert.match(banned?.evidence?.[0]?.detail || "", /Award-winning/);
    assert.ok(fromFile.notes.some(n => /From the profile in settings\.json: --banned\./.test(n)));
    const flagWins = await crawl(["--banned", "nothing like this"]);
    assert.ok(!flagWins.findings.some(f => f.check === "banned-claim"));
    assert.ok(!flagWins.notes.some(n => /From the profile/.test(n)));
  } finally {
    await server.close();
  }
});

test("a one-page crawl in seo-audit/page/ reads the audit's settings.json; a bad pattern there stops with a clear message", async () => {
  const root = tmp(),
    audit = join(root, "seo-audit"),
    page = join(audit, "page");
  mkdirSync(page, { recursive: true });
  writeFileSync(join(audit, "settings.json"), JSON.stringify({ profile: { banned: ["award-winning"] } }));
  assert.equal(profileArgs(page).banned, "award-winning", "the folder above");
  assert.deepEqual(profileArgs(join(root, "elsewhere")), {}, "only from inside seo-audit/");

  writeFileSync(join(audit, "settings.json"), JSON.stringify({ profile: { banned: "since (1990" } }));
  assert.throws(() => profileArgs(audit), /settings\.json: profile\.banned isn't a valid pattern/);
  await assert.rejects(
    node([join(SCRIPTS, "seo-crawl.mjs"), "--url", "http://127.0.0.1:9/", "--out", join(audit, "c.json")]),
    e => e.code === 2 && /profile\.banned isn't a valid pattern/.test(e.stderr) && !/\n\s+at /.test(e.stderr),
  );
});

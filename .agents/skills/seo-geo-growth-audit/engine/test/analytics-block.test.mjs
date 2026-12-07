// @ts-check
// Local patch P1 (FORK.md): the matcher that keeps renders and Lighthouse runs off the site's analytics.
import { test } from "node:test";
import assert from "node:assert/strict";
import { isAnalyticsHost, isAnalyticsRequest, lighthouseBlockedPatterns } from "../lib/analytics-block.mjs";
import { guardTab } from "../checks/render.mjs";

const SITE = "https://claims-org.example";

test("a listed host and its subdomains are analytics; a look-alike host is not", () => {
  assert.equal(isAnalyticsHost("www.google-analytics.com"), true);
  assert.equal(isAnalyticsHost("google-analytics.com"), true);
  assert.equal(isAnalyticsHost("EU.I.POSTHOG.COM."), true);
  assert.equal(isAnalyticsHost("notgoogle-analytics.com"), false);
  assert.equal(isAnalyticsHost("claims-org.example"), false);
});

test("the site's own proxy paths are refused for subresources and never for a page the audit opens", () => {
  assert.equal(isAnalyticsRequest(`${SITE}/ingest/e/?ip=1`, SITE, "XHR"), true);
  assert.equal(isAnalyticsRequest(`${SITE}/e/`, SITE, "Fetch"), true);
  assert.equal(isAnalyticsRequest(`${SITE}/e/`, SITE, "Document"), false);
  assert.equal(isAnalyticsRequest(`${SITE}/events/`, SITE, "Fetch"), false);
  assert.equal(isAnalyticsRequest("https://other.example/ingest/", SITE, "Fetch"), false);
  assert.equal(isAnalyticsRequest("https://www.googletagmanager.com/gtag/js?id=G-1", SITE, "Script"), true);
  assert.equal(isAnalyticsRequest("data:text/plain,x", SITE, "Image"), false);
});

test("a guarded tab fails an analytics request as BlockedByClient and a refused address as AddressUnreachable", async () => {
  const sent = [];
  let paused;
  const page = {
    on: (event, fn) => event === "Fetch.requestPaused" && (paused = fn),
    send: async (method, params) => void sent.push([method, params]),
  };
  await guardTab(page, async host => (host === "claims-org.example" ? ["203.0.113.9"] : null), SITE);
  const settle = () => new Promise(ok => setTimeout(ok, 0));
  paused({ requestId: "a", request: { url: "https://www.googletagmanager.com/gtag/js?id=G-1" }, resourceType: "Script" });
  paused({ requestId: "b", request: { url: "http://10.0.0.7/admin" }, resourceType: "XHR" });
  paused({ requestId: "c", request: { url: `${SITE}/app.js` }, resourceType: "Script" });
  await settle();
  const by = Object.fromEntries(sent.filter(([m]) => m.startsWith("Fetch.") && m !== "Fetch.enable").map(([m, p]) => [p.requestId, [m, p.errorReason]]));
  assert.deepEqual(by, {
    a: ["Fetch.failRequest", "BlockedByClient"],
    b: ["Fetch.failRequest", "AddressUnreachable"],
    c: ["Fetch.continueRequest", undefined],
  });
});

test("Lighthouse gets a pattern for each host, its subdomains, and each proxy path on the site", () => {
  const p = lighthouseBlockedPatterns(SITE);
  assert.ok(p.includes("*://google-analytics.com/*"));
  assert.ok(p.includes("*.google-analytics.com/*"));
  assert.ok(p.includes(`${SITE}/ingest/*`));
  assert.ok(p.includes(`${SITE}/e/*`));
});

// @ts-check
// Local patch (FORK.md, P1): a headless render or Lighthouse run must not reach the site's analytics or ads, or each
// audit load counts as a visit. data/analytics-block.json is the one list; the render guard (checks/render.mjs) and
// Lighthouse (checks/lighthouse.mjs) both read it through this module.
import { readFileSync } from "node:fs";

const LIST = JSON.parse(readFileSync(new URL("../data/analytics-block.json", import.meta.url), "utf8"));
const strings = (v, name) => {
  if (!Array.isArray(v) || !v.length || !v.every(s => typeof s === "string" && s))
    throw new Error(`data/analytics-block.json: ${name} must be a non-empty list of strings`);
  return /** @type {string[]} */ (v);
};
export const ANALYTICS_HOSTS = strings(LIST?.hosts, "hosts");
export const ANALYTICS_PATHS = strings(LIST?.sameOriginPaths, "sameOriginPaths");

/** Whether a host is a listed analytics host or a subdomain of one. @param {string} host */
export function isAnalyticsHost(host) {
  const h = String(host || "")
    .toLowerCase()
    .replace(/^\[|\]$/g, "")
    .replace(/\.$/, "");
  return ANALYTICS_HOSTS.some(d => h === d || h.endsWith(`.${d}`));
}

/** Whether a browser request goes to analytics: a listed host, or, on the audited site's own origin, a listed proxy
 * path for anything but the page itself (resourceType "Document" is a page the audit opens).
 * @param {string} url @param {string} siteOrigin @param {string} [resourceType] */
export function isAnalyticsRequest(url, siteOrigin, resourceType = "") {
  let u;
  try {
    u = new URL(url);
  } catch {
    return false;
  }
  if (!/^(https?|wss?):$/.test(u.protocol)) return false;
  if (isAnalyticsHost(u.hostname)) return true;
  return (
    resourceType !== "Document" && u.origin === siteOrigin && ANALYTICS_PATHS.some(p => u.pathname.startsWith(p))
  );
}

/** Lighthouse's --blocked-url-patterns values: every listed host and its subdomains, and the site's proxy paths.
 * @param {string} siteOrigin */
export const lighthouseBlockedPatterns = siteOrigin => [
  ...ANALYTICS_HOSTS.flatMap(d => [`*://${d}/*`, `*.${d}/*`]),
  ...ANALYTICS_PATHS.map(p => `${siteOrigin}${p}*`),
];

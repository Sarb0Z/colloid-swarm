// @ts-check
// Checks links to other sites. Runs only with the crawler's --outbound-links, since it visits other people's sites.
import { lookup } from "node:dns";
import { isPublic, pinnedGet } from "../lib/net.mjs";

// Re-exported for callers that import the address guard from here.
export { privateIp, isPublic, guarded } from "../lib/net.mjs";

const UA = "seo-supervisor-links",
  AT_ONCE = 4;

export const CHECKS = {
  "outbound-broken": [
    "CRAWL-07",
    "low",
    n => `${n} link(s) to other sites are broken`,
    "These links point at pages on other sites that answer 404 or 410, or at a host name that no longer exists: the page is gone. Visitors who follow them hit a dead end, and a page full of dead links looks neglected.",
    "Update each link to the page's new address, link to another source, or remove it. Links that couldn't be checked (the site turned the visit away or didn't answer) aren't counted here; the notes list them.",
  ],
  "outbound-to-home": [
    "CRAWL-07",
    "low",
    n => `${n} link(s) to pages on other sites now land on that site's home page`,
    "These links point at a page deeper in another site, which now redirects to that site's home page. The page was most likely removed (our own reading), so visitors land somewhere that doesn't match the link.",
    "Find the page's new address on that site, or link to another source, or remove the link.",
  ],
};

const ok = s => s >= 200 && s < 300;
// GET only when HEAD gets no 2xx, since some servers refuse HEAD. The body is never read, and a link that couldn't be
// reached isn't tried again.
const landed = (r, u) => (r.destroy(), { status: r.statusCode, finalUrl: u });
async function probe(url, o) {
  const head = await pinnedGet(url, { method: "HEAD", read: landed, ...o });
  if (head.reason || ok(head.status)) return head;
  return pinnedGet(url, { method: "GET", read: landed, ...o });
}
// A link to a page deeper than the home page that now lands on its site's home page: the page was probably removed
// and redirected there. Our own reading.
const bareOf = h => h.toLowerCase().replace(/^www\./, "");
const toHomeOf = r => {
  if (!ok(r.status) || !r.finalUrl) return false;
  const a = new URL(r.url),
    b = new URL(r.finalUrl);
  return a.pathname !== "/" && b.pathname === "/" && !b.search && bareOf(a.hostname) === bareOf(b.hostname);
};

// Private, local and reserved addresses are never visited: allow checks the address each connection uses, on every
// redirect, and dns (dns.lookup's signature) gives the answer that's checked and used.
export async function checkOutbound(urls, { limit = 100, timeout = 15000, allow = isPublic, dns = lookup } = {}) {
  const list = [...new Set(urls)].slice(0, limit),
    results = [],
    o = { allow, timeout, dns, headers: { "user-agent": UA, accept: "*/*" } };
  let next = 0;
  await Promise.all(
    Array.from({ length: Math.min(AT_ONCE, list.length) }, async () => {
      while (next < list.length) {
        const i = next++;
        results[i] = { url: list[i], ...(await probe(list[i], o)) };
      }
    }),
  );
  // 404, 410 and a host name with no DNS record are broken; a refusal, an error or no answer means the link couldn't be
  // checked. With no host resolving at all, the missing records are this computer's network.
  const resolved = results.some(r => r.status),
    gone = r => resolved && r.code === "ENOTFOUND";
  return {
    broken: results
      .filter(r => r.status === 404 || r.status === 410 || gone(r))
      .map(r =>
        gone(r)
          ? { url: r.url, status: null, reason: "its host name has no DNS record" }
          : { url: r.url, status: r.status },
      ),
    unreachable: results
      .filter(r => !gone(r) && (r.reason || (!ok(r.status) && r.status !== 404 && r.status !== 410)))
      .map(({ url, status, reason }) => ({
        url,
        ...(reason ? {} : { status }),
        reason: reason || `the site answered ${status}`,
      })),
    toHome: results.filter(toHomeOf).map(r => ({ url: r.url, finalUrl: r.finalUrl })),
  };
}

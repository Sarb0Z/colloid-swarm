// @ts-check
// Detects a firewall's bot challenge or block page served in place of the page.
import { stripNonContent, textOf, wordsOf } from "../lib/html.mjs";

// Who sent a bot challenge instead of the page, or null. Cloudflare sets cf-mitigated, AWS WAF x-amzn-waf-action.
// https://developers.cloudflare.com/cloudflare-challenges/challenge-types/challenge-pages/detect-response/
// https://docs.aws.amazon.com/waf/latest/developerguide/waf-captcha-and-challenge-actions.html
// Without those headers, only markers no real page carries count, the in-page ones on a near-empty page only.
// https://cloudlinux.zendesk.com/hc/en-us/articles/18915715479580-Splash-Screen-loops-until-an-IP-is-whitelisted
export function challengeOf(r) {
  const h = r.headers,
    body = r.body || r.peek || "";
  if (/^challenge$/i.test(h.get("cf-mitigated") || "")) return "Cloudflare";
  if (/^(challenge|captcha)$/i.test(h.get("x-amzn-waf-action") || "")) return "AWS WAF";
  if (/^challenge$/i.test(h.get("sg-captcha") || "") || /^https?:\/\/[^/]+\/\.well-known\/sgcaptcha\//.test(r.finalUrl))
    return "SiteGround";
  // Vercel's Security Checkpoint; x-vercel-mitigated is undocumented.
  // https://vercel.com/docs/vercel-firewall/firewall-concepts
  if (/^challenge$/i.test(h.get("x-vercel-mitigated") || "")) return "Vercel";
  const by =
    /<title>\s*Just a moment\.\.\.\s*<\/title>/i.test(body) && /\b_cf_chl_opt\b/.test(body)
      ? "Cloudflare"
      : /Please wait while your request is being verified/i.test(body)
        ? "Imunify360"
        : /\/\.well-known\/sgcaptcha\//.test(body)
          ? "SiteGround"
          : /<title>\s*Vercel Security Checkpoint\s*<\/title>/i.test(body)
            ? "Vercel"
            : null;
  return by && wordsOf(textOf(stripNonContent(body))).length < 50 ? by : null;
}
// Whose firewall served a 403 block page, or null: Cloudflare's Error 1020 or Vercel's deny.
// https://developers.cloudflare.com/support/troubleshooting/http-status-codes/cloudflare-1xxx-errors/error-1020/
// https://vercel.com/docs/vercel-firewall/firewall-concepts
export function blockOf(r) {
  if (r.status !== 403) return null;
  if (/^deny$/i.test(r.headers.get("x-vercel-mitigated") || "")) return "Vercel's firewall";
  if (r.headers.has("cf-ray") && /\bError\s*1020\b/i.test(textOf(stripNonContent(r.body || r.peek || ""))))
    return "Cloudflare's firewall (Error 1020)";
  return null;
}

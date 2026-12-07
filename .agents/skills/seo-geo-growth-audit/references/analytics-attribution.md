# Layer 5 — Analytics and Attribution

Measurement infrastructure: tag loading that protects performance, an event layer that actually fires, and attribution that survives from first touch to CRM row. The most common real-world failure is not a missing vendor — it is a vendor with nothing instrumented behind it.

## Contents

- Tag loading checks (AA-01 to AA-06)
- Event instrumentation checks (AA-07 to AA-09)
- Attribution checks (AA-10 to AA-17)
- Persistence and data-model checks (AA-18 to AA-21)
- Conversion integrity checks (AA-22 to AA-32)
- Adaptable pattern: deferred tag-manager loader
- Adaptable pattern: sessionStorage attribution module
- Anti-patterns

## Tag loading checks

| ID | Check | Verify by |
|----|-------|-----------|
| AA-01 | Tag manager load is deferred until first interaction or a timeout, protecting LCP (validated example: 5000ms timeout with scroll/click/touchstart/mousemove triggers, `{ once: true, passive: true }`) | Read the loader component; confirm in DevTools that gtm.js loads late |
| AA-02 | Loader uses the framework's script primitive with an after-hydration strategy once triggered | Loader component |
| AA-03 | Event listeners removed on both the load path and the unmount path | Loader component cleanup |
| AA-04 | noscript iframe fallback present | Root layout |
| AA-05 | dns-prefetch + preconnect for the tag-manager origin | Root layout head |
| AA-06 | Container ID from an environment variable, not hardcoded | Grep for the literal container ID |

## Event instrumentation checks

| ID | Check | Verify by |
|----|-------|-----------|
| AA-07 | Instrumentation depth: a tag vendor with ZERO custom events is analytics theater — pageviews alone cannot optimize a funnel (real failure mode: GTM shipped site-wide, not one `dataLayer.push` anywhere) | `grep -rn "dataLayer.push" src/` excluding the bootstrap snippet; count must be > 0 |
| AA-08 | Funnel stages emit events: `form_start`, `form_submit`, `lead_capture`, `cta_click`, `scroll_depth`, scheduling events (e.g. `calendly_scheduled` from the widget's postMessage) | Grep each event name; walk the form code |
| AA-09 | A conversion page (thank-you) exists AND key conversions also fire as events — a URL-based trigger breaks the moment the redirect changes | Thank-you route + event on the scheduling callback |

## Attribution checks

| ID | Check | Verify by |
|----|-------|-----------|
| AA-10 | First-touch attribution captured client-side into sessionStorage (validated example key: `leadSource`) with fields source/medium/campaign/term (+ content if campaigns use it) | Find the attribution module |
| AA-11 | Capture hierarchy: explicit `utm_*` params -> paid/social click IDs -> referrer hostname -> `direct` | Module logic |
| AA-12 | Click-ID coverage includes `gclid` and `msclkid`, not just `fbclid`/`twclid`/`li_fat_id` — Google Ads traffic is usually the expensive gap | Module's ID list |
| AA-13 | Timing rule: strip social/paid click IDs from the URL after capture, but KEEP `utm_*` in the URL until the analytics vendor has loaded — with a deferred tag manager (AA-01), stripping UTMs immediately destroys the vendor's own campaign attribution | Module: confirm it deletes click-ID params only |
| AA-14 | Auto-term assignment: organic/direct visits get the landing-page slug as term, so content attribution exists without campaigns | Module logic |
| AA-15 | OAuth-aware: sign-in round-trips (`?code=`, auth flags) do not overwrite stored attribution | Module's param handling |
| AA-16 | Internal links never mutated with UTM params (functions may exist as explicit no-ops — that is correct) | Grep for link-rewriting code |
| AA-17 | Outbound attribution bridge: a `buildUtmQueryString()`-style helper forwards stored attribution to external tools (scheduling, checkout) | Grep usages on external-widget URLs |

## Persistence and data-model checks

| ID | Check | Verify by |
|----|-------|-----------|
| AA-18 | Attribution is PERSISTED to the datastore on lead creation, not only forwarded to chat/CRM notifications — Slack messages are not queryable (real failure mode: UTM in every notification, zero UTM columns written) | Lead table schema + the insert call |
| AA-19 | Lead model carries attribution fields (source/medium/campaign/term, referrer, landing page) and a status pipeline (`new -> contacted -> qualified -> proposal_sent -> closed_won/lost`) | Schema |
| AA-20 | No dead models: every analytics/lead table in the schema has code writing to it (real failure mode: a perfectly designed lead model with zero references while inserts go to a bare contacts table) | Grep model names across the codebase |
| AA-21 | Server-side forwarding to CRM/notification channels includes the attribution, and notification sends are environment-gated (production or explicit override flag) | Notification builder + env checks |

## Conversion integrity checks

| ID | Check | Verify by |
|----|-------|-----------|
| AA-22 | A site with a conversion goal (signup, install, lead magnet, purchase) and no measurement at all is a blocking finding, not "not applicable" | Grep for any analytics client, server-side event, or CDN beacon; walk the main conversion and ask what records it |
| AA-23 | Every conversion path fires its event: paid, free, $0 after a promo code, redirect returns, and webhook-only completions | List the paths from the checkout and signup code; trigger each in a test environment (real failure mode: purchase steps never fired for checkouts a promo code discounted to $0) |
| AA-24 | A server-side conversion (measurement-protocol purchase, webhook-driven signup) carries the browser's analytics client or session ID, captured on the page and passed through checkout metadata, so it joins the visitor's session | Read the server event payload; an ID minted by the payment provider puts the funnel before the purchase under a different identity |
| AA-25 | Links in product-sent emails that bring people back or invite others (share a report, invite a colleague, activation emails) carry a source or campaign parameter | Grep the mailer templates' link builders; without it, invite-driven signups report as direct |
| AA-26 | Environment-switched measurement behaves per environment: analytics on in production only, and a build-time-inlined flag (`NEXT_PUBLIC_*`, `VITE_*`) is never relied on to differ between staging and production from one build | Read where each flag is evaluated; one artifact cannot serve both environments when the value is inlined at build |
| AA-27 | A hand-off to another origin (marketing site to app subdomain, checkout host, scheduling or form vendor) carries the UTM parameters, the ad click ID (`gclid`, `msclkid`, `fbclid`), and the analytics client ID (a cross-domain linker or an explicit parameter), so the conversion on the far side joins the visit that earned it. Moving that hand-off to a new target re-tests attribution before the old one is retired | Click through each hand-off with tagged parameters and read the URL and the far side's first event; a conversion that reports as direct or self-referral on the far side has lost the chain |
| AA-28 | Each completed form or checkout fires exactly one conversion: no double fire from both a platform's built-in success event and a tag-manager trigger, and no repeat when the confirmation page reloads or is revisited | Submit once in a test environment and count conversion hits in the network log; reload the confirmation page and count again |
| AA-29 | Every third-party tag is inventoried with an owner and a purpose; tags that need consent where the site operates load only after it; session replay and heatmap tools mask form inputs so personal data never reaches them | List the script hosts a page loads (the quick audit prints them); read the consent wiring; record a replay of a form fill and look for the typed values |

| AA-30 | Every outside host a page loads is named in the privacy policy, by name or by category with the purpose, and the policy lists nothing the site does not load. GDPR Article 13(1)(e) requires telling people the recipients of their personal data when it is collected; a tag that receives the visitor's address and page is a recipient. The ePrivacy Directive's Article 5(3) adds consent for non-essential storage or reads on the device (https://eur-lex.europa.eu/eli/reg/2016/679/oj and https://eur-lex.europa.eu/eli/dir/2002/58/oj, named here and not re-read on 2026-12-07; the owner's counsel decides what the law requires) | `third-parties.json` in the run folder (hosts per sampled page, from a real browser load) against the policy text; a host in one and not the other is the finding, owner `owner` for the wording and `agent` for removing a dead tag |
| AA-31 | A lead's source reaches the CRM, proved with a test lead. Visit with `?utm_source=audit&utm_medium=test&utm_campaign=<run date>`, submit the form once in a test environment or with the owner's agreement, and find that lead in the CRM or the notification with the three values. AA-18 to AA-21 read the code; this reads the result. A pass in the code with no source in the record is a failed check (a lead with no source is a lead no report can credit). Working rule | The record the CRM or notification holds for the test lead; without access, `not obtained:` with `needs operator: a look at the test lead` |
| AA-32 | Links the brand publishes off-site carry campaign tags: the site's links from its profiles, newsletter, email signatures, press kit, partner pages and app-store listing use the written naming convention (`utm_source`, `utm_medium`, `utm_campaign`). Google Analytics: "you should always use utm_source, utm_medium, and utm_campaign" (https://support.google.com/analytics/answer/10917952). A tag on an internal link is the opposite mistake (AA-16) | The links from the profiles in the profile file's connections list; `acquisition-audit`'s `surfaces.py` lists those it finds |

## Adaptable pattern: deferred tag-manager loader (Next.js App Router)

```jsx
'use client';
import Script from 'next/script';
import { useEffect, useState } from 'react';

const EVENTS = ['scroll', 'click', 'touchstart', 'mousemove'];

export default function TagManager() {
  const [load, setLoad] = useState(false);
  useEffect(() => {
    let done = false;
    const fire = () => {
      if (done) return;
      done = true;
      setLoad(true);
      EVENTS.forEach((e) => window.removeEventListener(e, fire));
    };
    const timer = setTimeout(fire, 5000); // ship-validated ceiling: analytics still catches the session
    EVENTS.forEach((e) => window.addEventListener(e, fire, { once: true, passive: true }));
    return () => {
      clearTimeout(timer);
      EVENTS.forEach((e) => window.removeEventListener(e, fire));
    };
  }, []);
  if (!load) return null;
  return (
    <Script id="gtm" strategy="afterInteractive">
      {`(function(w,d,s,l,i){w[l]=w[l]||[];w[l].push({'gtm.start':new Date().getTime(),event:'gtm.js'});var f=d.getElementsByTagName(s)[0],j=d.createElement(s),dl=l!='dataLayer'?'&l='+l:'';j.async=true;j.src='https://www.googletagmanager.com/gtm.js?id='+i+dl;f.parentNode.insertBefore(j,f);})(window,document,'script','dataLayer','${process.env.NEXT_PUBLIC_GTM_ID}');`}
    </Script>
  );
}
```

## Adaptable pattern: sessionStorage attribution module

```javascript
const KEY = 'leadSource';
const UTM_KEYS = ['source', 'medium', 'campaign', 'term'];
const CLICK_IDS = { gclid: 'google-ads', msclkid: 'bing-ads', fbclid: 'facebook', twclid: 'twitter', li_fat_id: 'linkedin' };

export function initLeadSource(pathname) {
  const url = new URL(window.location.href);
  const stored = read();
  const utm = Object.fromEntries(
    UTM_KEYS.map((k) => [k, url.searchParams.get(`utm_${k}`)]).filter(([, v]) => v)
  );
  if (Object.keys(utm).length) {
    save(utm); // keep utm_* in the URL: the deferred analytics vendor still needs them
  } else if (!stored) {
    const clickId = Object.keys(CLICK_IDS).find((k) => url.searchParams.get(k));
    save({
      source: clickId ? CLICK_IDS[clickId] : referrerSource() || 'direct',
      medium: clickId ? 'paid' : document.referrer ? 'referral' : 'none',
      term: slugOf(pathname),
    });
  }
  stripClickIds(url); // remove ONLY click-ID params via history.replaceState
}

export function buildUtmQueryString() {
  const a = read();
  if (!a) return '';
  const p = new URLSearchParams();
  UTM_KEYS.forEach((k) => a[k] && p.set(`utm_${k}`, a[k]));
  return p.toString();
}
```

## Anti-patterns

| Anti-pattern | Why it is bad | Fix |
|--------------|---------------|-----|
| Analytics theater (vendor loaded, zero events) | Funnel is unmeasurable; every CRO decision is a guess | Instrument the funnel stages (AA-07/08) |
| Stripping `utm_*` from the URL before analytics loads | Deferred vendor never sees the campaign; sessions report as direct | Strip click IDs only; keep UTMs (AA-13) |
| UTM params appended to internal links | Session fragmentation, duplicate URLs, self-referral noise | Store once in sessionStorage; never rewrite internal links (AA-16) |
| Loading the tag manager immediately | Blocks LCP; performance pays for measurement | Defer until interaction/timeout (AA-01) |
| "No analytics" scored as not applicable | A funnel nobody measures cannot be improved or defended | AA-22 |
| Attribution that dies in Slack | Notifications are not a database; cohort analysis impossible | Persist attribution columns on the lead row (AA-18) |

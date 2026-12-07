# Layer 6c — Lead Capture and Conversion

The machinery that turns organic visitors into recorded leads. Audit for capture coverage (including abandonment), abuse protection on every public write endpoint, and conversion elements on high-intent pages.

## Contents

- Lead capture checks (LC-01 to LC-12)
- Abuse protection checks (LC-13 to LC-15)
- Conversion element checks (LC-16 to LC-25)
- Lead magnet and list checks (LC-26 to LC-32)
- Mailing checks (LC-33 to LC-35)
- Email authentication and lead-endpoint checks (LC-44 to LC-46; sources: https://www.rfc-editor.org/rfc/rfc7208, https://www.rfc-editor.org/rfc/rfc6376, https://www.rfc-editor.org/rfc/rfc7489, https://support.google.com/a/answer/81126, https://owasp.org/API-Security/editions/2023/en/0x00-header/; named here and not re-read on 2026-12-07)
- Claim and CTA integrity checks (LC-36 to LC-43)
- Reference: landing-page order in shipped products
- Adaptable pattern: partial lead capture
- Anti-patterns

## Lead capture checks

| ID | Check | Verify by |
|----|-------|-----------|
| LC-01 | Contact flow breaks into micro-commitments — a state machine of small screens (identify -> qualify -> schedule) rather than one long form | Walk the form component's states |
| LC-02 | Dormant funnel components are not counted as implemented: built-but-unmounted step forms, commented-out entry points | Grep for imports of each funnel component; unreferenced = absent |
| LC-03 | OAuth pre-fill (Google sign-in populates name/email) to cut typing friction | Form component |
| LC-04 | Work-email gating: personal domains blocked against an explicit blocklist (~40 domains), WITH a visible opt-in override ("I don't have a work email") so real leads are not lost | Find the domain list + the override checkbox |
| LC-05 | Partial lead capture: after N minutes with a valid email in the field, capture it even without submit (pattern below; validated value 120000ms) | Form effect hooks |
| LC-06 | Partial captures deduplicated per session (sessionStorage key per email) so abandoners are not spammed into the CRM repeatedly | Dedupe key in the capture effect |
| LC-07 | International phone input: country flags, search, auto-format | Form dependencies |
| LC-08 | Validation on both client and server | Form + API route |
| LC-09 | Lead magnet: email-only capture for downloadable resources, unique-email constraint, automated delivery via a transactional email provider | Magnet component + API + mailer |
| LC-10 | New leads notify the team on their channels (Slack/Discord/Notion or CRM API) immediately | Lead API route (attribution content of these messages is an analytics-layer check) |
| LC-11 | Privacy/GDPR request flow (profile deletion, data request) exists and is bot-protected | Route + its captcha |
| LC-12 | Thank-you/confirmation page as a stable conversion anchor | Route exists; scheduling flows land on it |

## Abuse protection checks

| ID | Check | Verify by |
|----|-------|-----------|
| LC-13 | Score-based invisible bot verification on primary forms (reCAPTCHA v3/Enterprise, Turnstile, or equivalent): threshold around 0.5, a fallback path when the primary check errors, and dev-environment bypass gated so production always enforces | Client + server verification code |
| LC-14 | EVERY public write endpoint protected — sweep contact, comments, subscribe, delete-request routes for captcha or rate limiting, including forms that post straight from the browser to a third-party email relay (real failure mode: hardened contact form next to a completely open comments endpoint) | List `POST` routes; grep each for verification/rate-limit tokens |
| LC-15 | Rate limiting on lead/comment APIs as the second layer behind captcha | Middleware or per-route limiter |

## Conversion element checks

| ID | Check | Verify by |
|----|-------|-----------|
| LC-16 | One reusable, accessible CTA/button component | Component library |
| LC-17 | Contextual CTAs: "Hire {tech}" on tech pages, "View profile" on cards, topic-matched CTAs on posts — not one generic "Contact us" everywhere | Grep CTA text builders |
| LC-18 | Sticky CTA on high-intent pages (profiles, pricing, comparison) | Sticky components |
| LC-19 | CMS feature flags toggle page sections without deploys (default-on `show* !== false` gating) — lightweight A/B and kill-switches | CMS schema + template gating |
| LC-20 | Social proof near the ask: testimonials filtered by context, streamed with skeleton fallbacks so they never block the page | Testimonial section + Suspense wrapper |
| LC-21 | Comparison content (vs competitor, vs status quo) on decision pages | Components |
| LC-22 | Risk reversal: trial offer with specific terms stated | Trial component/copy |
| LC-23 | Interactive pricing/rate calculator that ends in a contact CTA | Calculator + its submit path |
| LC-24 | Free tools carry attribution and a conversion path (built-by credit + relevant hire/buy CTA) | Tool page templates |
| LC-25 | Landing copy is concrete: a benefit grid of 3-6 specific value propositions, and copy built on specificity, risk reversal, and social proof rather than adjectives; the hero pairs an outcome headline and the primary CTA with a one-line trust strip (what access the product needs, what the user installs, how to cancel) | Read the hero + benefits sections of the top landing page |

## Lead magnet and list checks

| ID | Check | Verify by |
|----|-------|-----------|
| LC-26 | Every form's required configuration (relay keys, endpoint URL) is validated at build or boot, and a test submission is verified end to end in each environment | A build without the keys renders a working-looking form that fails only at submit; check what the build and the first page load do when a key is missing |
| LC-27 | A gated asset is not statically reachable, and its send path runs server-side behind abuse protection; a browser-held relay key with the recipient taken from the form turns the form into a relay that mails anyone | Request the asset's URL directly; read the email template's recipient field and where the send credential lives |
| LC-28 | The opt-in mode is stated and justified: double opt-in for any list that will be mailed, single opt-in only as a recorded decision naming its abuse risk; each row stores the consent text version and an unsubscribe token before the first send | Signup handler + schema + the decision record |
| LC-29 | The signup endpoint reveals nothing and absorbs abuse: the same response for new and already-listed addresses; a filled honeypot returns success and writes nothing; a global rate limit on top of per-IP limits; raw addresses kept out of logs; an insert-only database login; any return-to parameter accepted only as a same-site path | Read the handler and its logging; probe a duplicate address and a `//other-host` return path |
| LC-30 | A failed lead write raises an alert | A digest that counts stored rows reads a failing insert as no demand |
| LC-31 | A public lookup or calculator that triggers a paid vendor call is rate-limited per IP, checks coverage before calling, and returns only what the page needs | Trace the handler to the vendor call |
| LC-32 | An eligibility or coverage dead end ("not available in your area yet") captures the visitor into a waitlist with the reason and the page it came from, rather than ending the funnel. Refusals are told apart by cause: "not available here" only when ineligibility is confirmed, and a missing, expired, or unreadable input gets a page saying what to fix; each refusal is logged with its reason so the funnel can count them | Walk each refusal path with a confirmed-ineligible input and with a malformed one |

## Mailing checks

| ID | Check | Verify by |
|----|-------|-----------|
| LC-33 | Bounce and complaint feedback reaches a suppression list the sender honours; a fallback provider takes over only on transient errors (4xx, network), never on configuration errors it would mask | The provider webhook handler and the send path |
| LC-34 | Unsubscribe works in one click by POST (`List-Unsubscribe` with `List-Unsubscribe-Post`), and the GET link shows a confirmation page that changes nothing — mail scanners prefetch links; list mail carries the sender's legal footer | Read the unsubscribe routes and a rendered template |
| LC-35 | Every emailed button has a plain-link fallback beneath it and renders in Outlook; confirmation and sign-in links resolve to the environment's own origin, which is on the auth provider's redirect allowlist | Render the templates; trigger a signup from staging and follow the link |

## Email authentication and lead-endpoint checks

| ID | Check | Verify by |
|----|-------|-----------|
| LC-44 | A domain that collects leads and sends mail to them authenticates its mail: an SPF record (RFC 7208) naming the sending services, DKIM signing for each service that sends as the domain (RFC 6376), and a DMARC record (RFC 7489) with a policy and a reporting address. Google's and Yahoo's sender rules require SPF and DKIM and a DMARC record of at least `p=none` for bulk senders; a domain with no DMARC record is Worth doing, SPF or DKIM missing on a domain that mails leads is Serious. Note each service the profile names (the form relay, the newsletter tool) and check it signs | `dns-email.json` in the run folder: `dig +short TXT <domain>`, `dig +short TXT _dmarc.<domain>`, and `dig +short TXT <selector>._domainkey.<domain>` for each selector the sending services document; a selector that cannot be guessed is `not obtained:` with `needs operator: the service's DKIM selector` |
| LC-45 | A lead endpoint accepts only what its form sends and limits what one caller can do. It checks the origin or a token, takes only the declared fields up to a stated size, answers one status for success and one for failure, limits calls per address, and does not let the response reveal whether an address is already on file (LC-29). OWASP's API security list names unrestricted resource consumption and unrestricted access to a sensitive business flow among the top API risks. This adds the endpoint's own limits to LC-13 to LC-15 | The route's code; send a body twice the stated size and a field the form lacks to a test environment and read both answers |
| LC-46 | The site passes the claims it makes about itself. A page that says it is fast, accessible, secure, private or "SEO-friendly" is tested against that claim: its speed lab result, an accessibility scan, its security headers and its tag list. A claim the site fails is a finding on the claim (LC-37), not on the check it failed. Working rule | Each such claim in the sampled pages' text; the check that tests it |

## Claim and CTA integrity checks

| ID | Check | Verify by |
|----|-------|-----------|
| LC-36 | The primary above-the-fold CTA reaches the product's primary conversion — the store or install for an app, signup for SaaS — not a support form | Click the hero CTA |
| LC-37 | Every claim is bounded by evidence: numeric social proof ("12,000+ users", "5.0 rating") has a source; illustrative results are labelled as samples; "exact" and comparative claims stay within what the product measures; a hidden or commented-out component leaves no claim string live in the content layer. A live counter (customers served, savings delivered) has one source shared by every page that shows it, and its fallback when that source fails is hidden or labelled, never a stale hardcoded figure presented as live | Grep the content files for numbers and superlatives and trace each; compare the same counter across pages and with its data source switched off |
| LC-38 | Plan, price, and free-tier claims match the store listing and the product (see GE-09), on every surface: old landing pages, partner pages, and llms.txt carry the current prices, and a payment-timing promise in a title or headline ("pay nothing unless…", "free until…") matches when the product actually charges | Compare the pricing and FAQ copy with the listing and the in-app purchases; grep every page and file for each retired price; read the checkout for when payment is taken |
| LC-39 | A deploy check blocks placeholder copy (`[Hero headline — …]`, lorem ipsum, template slogans) from shipping | The deploy script or CI; grep the built pages |
| LC-40 | Pages an app store requires (privacy policy, account deletion, support) are reachable on the web, match the URLs in the listing, are named for what they contain, and are indexed or `noindex` by decision | Fetch each URL from the listing |
| LC-41 | Every claim about where or whom the product serves — the trust line, testimonials, FAQ answers, `areaServed` in structured data, meta descriptions — matches the markets it serves today, and eligibility is enforced on the server, not only in the copy | After any change to the served markets, grep pages, schema, and sitemap for the regions that were dropped |
| LC-42 | A referral or partner programme works end to end: the referral link or code survives every redirect, signup, and checkout step and reaches the order or account record, and the terms (reward, commission, who qualifies) read the same on every page that states them | Follow a referral link through signup in a test environment and find the code on the resulting record; grep pages for each stated reward |
| LC-43 | Comparison and "best X" pages disclose the publisher's interest when the publisher ranks itself, date the competitor facts they state, and cite where each came from | Read each comparison page for a disclosure and dated sources; a competitor price with no date goes stale silently |

## Reference: landing-page order in shipped products

Not a check; a starting order to compare against. Product-led landing pages that convert tend to run: hero (outcome headline, primary CTA, trust strip), how it works or features, proof (named testimonials, a labelled sample result), FAQ handling objections, closing CTA, then support material and contact. A page whose only CTA sits below the FAQ, or whose proof precedes any statement of what the product does, is worth a look.

## Adaptable pattern: partial lead capture

Reuse the main lead endpoint with an email-only flag — a separate partial-leads endpoint is a second thing to secure and monitor:

```jsx
useEffect(() => {
  if (!email || !isValidWorkEmail(email)) return;
  const dedupeKey = `partialLead:${email.toLowerCase()}`;
  if (sessionStorage.getItem(dedupeKey)) return;

  // 120000ms validated in production: long enough to mean abandonment,
  // short enough that the tab is usually still open
  const timer = setTimeout(async () => {
    await fetch('/api/contact', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({
        email,
        emailOnlyLead: true,
        leadSource: getLeadSource(),        // stored attribution
        pageUrl: window.location.pathname,
        recaptchaToken: await getToken(),   // partial leads still verify
      }),
    });
    sessionStorage.setItem(dedupeKey, 'true');
  }, 120000);
  return () => clearTimeout(timer);
}, [email]);
```

## Anti-patterns

| Anti-pattern | Why it is bad | Fix |
|--------------|---------------|-----|
| One hardened form, other write endpoints open | Spam finds the weakest endpoint (comments are the classic hole) | Sweep every public POST (LC-14) |
| Work-email gate without an override | Founders and freelancers with personal emails bounce silently | Explicit opt-in checkbox (LC-04) |
| Partial capture without dedupe | The same abandoner floods notifications every visit | sessionStorage dedupe key (LC-06) |
| A lead magnet gated only in the browser | The asset is public and the send path is an open relay | Server-side send, asset off the public path (LC-27) |
| Building funnel steps that never mount | Effort spent, zero leads captured, audits overcount capability | Verify mounting, not existence (LC-02) |

# Attack classes

What to look for in the evidence of a live scan, one section a class. Read the
sections that match what the crawl found.

- **Signals** can be read straight from `crawl.jsonl`, which holds each page's
  response headers, body and forms.
- **Constraints** describe the careful way to test a class by hand. They do not
  limit the active checks of `SKILL.md`, step 5: where the operator's scope
  includes active testing, the active scan attacks each class that has an
  **Active checks** line, and the constraints are for what you send yourself. To
  run one class alone, add its tag: `-dast -tags sqli`.
- The markers `smcp` and `SMCP_…` are harmless text to search for in a response.

## Contents

- **access-control:** [idor](#access-controlidor), [bola](#access-controlbola), [bfla](#access-controlbfla), [role-escalation](#access-controlrole-escalation), [privilege-escalation](#access-controlprivilege-escalation)
- **authentication:** [auth-bypass](#authenticationauth-bypass), [jwt](#authenticationjwt), [session](#authenticationsession), [password-reset](#authenticationpassword-reset), [magic-link](#authenticationmagic-link), [oauth](#authenticationoauth)
- **injection:** [sql](#injectionsql), [nosql](#injectionnosql), [command](#injectioncommand), [xss](#injectionxss), [ssrf](#injectionssrf), [path-traversal](#injectionpath-traversal), [ssti](#injectionssti), [xxe](#injectionxxe)
- **api:** [rate-limit](#apirate-limit), [mass-assignment](#apimass-assignment), [excessive-data-exposure](#apiexcessive-data-exposure), [cors](#apicors), [csrf](#apicsrf), [open-redirect](#apiopen-redirect), [webhook](#apiwebhook), [sensitive-data](#apisensitive-data), [cache-poisoning](#apicache-poisoning), [deserialization](#apideserialization), [graphql](#apigraphql), [web-cache-deception](#apiweb-cache-deception)
- **business-logic:** [payment-abuse](#business-logicpayment-abuse), [coupon-abuse](#business-logiccoupon-abuse), [workflow-bypass](#business-logicworkflow-bypass), [race-condition](#business-logicrace-condition)
- **files:** [upload](#filesupload), [insecure-access](#filesinsecure-access)
- **config:** [env-leak](#configenv-leak), [debug-endpoint](#configdebug-endpoint), [security-headers](#configsecurity-headers), [error-leakage](#configerror-leakage)
- **headers:** [clickjacking](#headersclickjacking)
- **configuration:** [secret-scanning](#configurationsecret-scanning)
- **infrastructure:** [dependency-risk](#infrastructuredependency-risk), [cloud-storage-exposure](#infrastructurecloud-storage-exposure)
- **multi-tenant:** [isolation](#multi-tenantisolation)

## access-control.idor

Insecure Direct Object Reference (IDOR). Severity focus: high.

Goal: Verify that the authenticated principal owns or may access every requested object.

Evidence required: the same object request from at least two principals with different ownership
scopes, including response status and returned data.

Constraints: use read operations only. Do not enumerate unrelated records or modify data.

Coverage: needs the account comparison in `SKILL.md`, step 6. One account's evidence supports no finding.

## access-control.bola

Broken Object Level Authorization (BOLA). Severity focus: high.

Goal: Verify that object-level authorization is enforced on each API endpoint that returns,
mutates, or deletes a single object.

Evidence required: at least two principals with different ownership scopes, the same endpoint
and object identifier, and response status and data for the foreign principal.

Constraints: use read operations only. Do not issue mutating requests against another tenant.

Coverage: needs the account comparison in `SKILL.md`, step 6. One account's evidence supports no finding.

## access-control.bfla

Broken Function Level Authorization (BFLA). Severity focus: high.

Goal: Verify that higher-privilege functions reject anonymous and lower-privilege principals.

Evidence required: the same protected function requested anonymously, by a lower-privilege
principal, and by an authorized principal, with response status and returned data.

Constraints: use read operations only. Do not execute state-changing administrative actions.

Coverage: needs the account comparison in `SKILL.md`, step 6. One account's evidence supports no finding.

## access-control.role-escalation

Role escalation via mass assignment / role parameter tampering. Severity focus: critical.

Signals: a crawled form with a field named `role`, `roles`, `is_admin`, `isAdmin`, `permissions`, `scope` or `admin`.

Goal: Identify endpoints that accept user-provided `role`, `is_admin`, `permissions`,
`scope` or similar fields and bind them to server-side models without an allowlist.

Evidence required: form fields, JSON request bodies inferred from inline scripts, profile
update endpoints, registration endpoints.

Constraints: never actually escalate privileges; only inspect whether suspicious fields are
accepted, never assert against production tenants.

Output: severity critical when a write endpoint binds role-like fields; confidence high
only when the field is observed to be honored.

## access-control.privilege-escalation

Vertical / horizontal privilege escalation. Severity focus: critical.

Goal: Detect whether a lower-privileged user can reach higher-privileged functionality
(vertical) or another peer's resources (horizontal).

Evidence required: two principals in different roles; protected endpoint list; response
codes and returned data for both principals on each endpoint.

Constraints: read-only probing; never use the higher-privileged account to mutate data on
behalf of the lower-privileged one.

Output: severity critical with high confidence ONLY when differential evidence shows the
lower role receives data/2xx for protected functionality; otherwise low confidence.

Coverage: needs the account comparison in `SKILL.md`, step 6. One account's evidence supports no finding.

## authentication.auth-bypass

Authentication bypass surfaces. Severity focus: critical.

Signals: an account, dashboard, billing, profile, settings or admin address that answers 2xx without a session; an `x-debug-mode` or `x-bypass-auth` response header.

Goal: Identify endpoints that appear to require auth but are reachable unauthenticated, and
detect common bypass vectors (missing middleware, debug overrides, header trust).

Evidence required: protected-looking paths (account, dashboard, billing, admin),
unauthenticated response codes, presence of header-based auth bypass headers
(X-Original-URL, X-Rewrite-URL, X-Forwarded-User).

Constraints: only inspect responses; never brute force credentials; never spray tokens.

Output: severity critical only when an authenticated route is observed returning 2xx
unauthenticated. Otherwise medium with low confidence and a suggested manual follow-up.

## authentication.jwt

JWT issuance and validation hygiene. Severity focus: high.

Signals: a `Set-Cookie` or body value starting `eyJ` whose decoded header says `alg: none`.

Goal: Detect weak JWT practices: alg=none acceptance, weak HMAC keys, long-lived tokens,
missing audience/issuer validation, sensitive claims in the payload.

Evidence required: tokens visible in response bodies, Authorization headers, set-cookie,
`__Secure-` prefixed cookies, login response payloads.

Constraints: do NOT attempt to forge tokens; do NOT submit alg=none tokens at endpoints
on hosts that are not local; only DECODE captured tokens for inspection.

Output: severity high when alg=none/HS256-with-likely-weak-secret/long-lived tokens are
observed; confidence high only when a token is captured AND decoded.

## authentication.session

Session cookie hygiene. Severity focus: high.

Signals: a cookie named like `sid`, `session`, `sess`, `auth`, `token` or `jwt` without `HttpOnly`, `Secure` or `SameSite`.

Goal: Verify session/auth cookies use Secure, HttpOnly and SameSite attributes appropriate
to the deployment.

Evidence required: Set-Cookie headers from login flows and authenticated pages.

Output: severity scaled by cookie purpose (session > preferences). Confidence high when
the cookie attributes are directly inspected.

## authentication.password-reset

Password reset flow safety. Severity focus: high.

Goal: Inspect the password reset flow for token predictability, lack of invalidation after
use, host header injection, user enumeration via differing error messages.

Evidence required: reset-password URLs discovered during crawl, response bodies that vary
based on whether the email exists, any reset emails shown in test fixtures.

Constraints: do NOT trigger real password resets at scale; cap to 2 reset requests per scan;
do NOT brute-force tokens.

Output: severity high when token reuse is observed or host header is reflected; confidence
medium without dynamic verification.

## authentication.magic-link

Magic-link replay and expiry. Severity focus: high.

Goal: Verify that magic links expire, are single-use, are bound to the requesting user
agent / IP where appropriate, and do not log in the wrong account on email mismatch.

Evidence required: magic-link redemption endpoints, replay attempt response, token length
and entropy assessment.

Constraints: no token brute-forcing; max 2 redemption attempts per token.

Output: severity high when a token can be replayed; confidence high only when the second
redemption was actually attempted and succeeded against a non-production target.

## authentication.oauth

OAuth / SSO misconfiguration. Severity focus: high.

Goal: Detect open redirect via redirect_uri, missing state/PKCE, weak scope validation,
token leakage via referer.

Evidence required: OAuth start endpoints, callback URLs, presence of `state` parameter,
presence of `code_challenge` for public clients.

Constraints: never exchange tokens beyond local/staging; never use a real provider in test.

Output: severity high for missing state / weak redirect validation; confidence medium
unless the flow was directly initiated by the tester.

## injection.sql

SQL injection surface review. Severity focus: critical.

Active checks: `sqli`.

Signals: an address or error text naming SQL, MySQL, Postgres, SQLite, ODBC or an `ORA-` code.

Goal: Identify endpoints likely vulnerable to SQLi: unparameterized queries, error-based
leakage in responses, ORDER BY/limit/raw filters.

Evidence required: query-string parameters on discovered endpoints, response bodies that
echo input, error messages mentioning SQL/database engines.

Constraints: NO destructive payloads. Use only benign markers (e.g. single quote, comment
sequence) to detect parser errors. Never UNION/DROP. Never enumerate data.

Output: severity high when DB error strings appear with benign markers; confidence medium
without payload confirmation.

## injection.nosql

NoSQL injection surface review. Severity focus: high.

Active checks: none. Send the operator payload yourself where the scope allows it.

Goal: Detect endpoints whose JSON bodies are forwarded into NoSQL queries (MongoDB,
CouchDB) without operator-key filtering. Common pattern: `{ email: { $gt: "" } }`
bypasses login.

Evidence required: login/search endpoints accepting JSON bodies, parameters that look like
filters (q, filter, where).

Constraints: do NOT submit operator payloads; only flag risky-shaped endpoints for manual
verification.

Output: severity high when an auth endpoint accepts arbitrary JSON; confidence low without
manual confirmation.

## injection.command

OS command injection surface. Severity focus: critical.

Active checks: `cmdi`.

Goal: Detect endpoints that shell out (image processors, PDF generators, ping/diagnostic
utilities, git clone interfaces).

Evidence required: URL paths containing diag/ping/convert/export, file-format parameters,
response timing differences with benign markers.

Constraints: NO shell metacharacters injected; only inspect routes and parameter shapes.

Output: severity critical with high confidence ONLY on confirmed code execution evidence;
otherwise flag as manual-review with low confidence.

## injection.xss

Cross-Site Scripting (reflected/stored). Severity focus: high.

Active checks: `xss`.

Signals: an HTML page without a `Content-Security-Policy` header.

Goal: Identify pages that reflect URL parameters without contextual encoding, or accept
user content that is rendered without sanitization.

Evidence required: pages whose response contains literal query-string values; absence of
Content-Security-Policy headers; absence of X-XSS-Protection; framework templating in use.

Constraints: NO live payload injection; use only `__SMCP_XSS__` as a benign marker if any.

Output: severity high when reflection observed without encoding; confidence medium without
browser-driven verification.

## injection.ssrf

Server-Side Request Forgery (SSRF). Severity focus: critical.

Active checks: `ssrf`.

Signals: a parameter named `url`, `target`, `callback`, `webhook`, `image_url`, `next` or `redirect`.

Goal: Detect endpoints that accept a URL/host parameter and fetch it server-side without
an allowlist (image proxies, webhook testers, OEmbed lookups).

Evidence required: parameters named `url`, `target`, `callback`, `webhook`, `image_url`,
`redirect`, `next`.

Constraints: NEVER point a candidate SSRF endpoint at 169.254.169.254 or any cloud
metadata IP. Flag suspicious shape only.

Output: severity critical with high confidence ONLY if metadata service was reached;
otherwise medium, low confidence.

## injection.path-traversal

Path traversal in file-serving endpoints. Severity focus: high.

Active checks: `lfi`.

Goal: Detect endpoints that serve files based on user-supplied paths/IDs without canonical
path normalization and allowlist.

Evidence required: endpoints with `filename`, `file`, `path`, `template`, `download`
parameters; response Content-Type when served.

Constraints: do NOT submit `../etc/passwd` style probes; only flag suspicious shapes.

Output: medium severity, low confidence unless dynamic verification is performed manually.

## injection.ssti

Server-side template injection (SSTI). Severity focus: critical.

Active checks: `ssti`.

Goal: Identify endpoints that render user input through a server-side template engine
(Jinja2, Twig, Freemarker, Velocity, ERB, Handlebars, Razor). SSTI commonly escalates to RCE.

Evidence required: parameters or body fields whose value is reflected into HTML/text; a
guarded arithmetic canary that the server *evaluates* rather than echoes verbatim.

Method (non-destructive): submit a benign expression in several template syntaxes at once —
`smcp{{7*7}}${7*7}#{7*7}<%=7*7%>`. If the response contains `smcp49` (and NOT the literal
`{{7*7}}`), a template engine evaluated the input. Do NOT attempt RCE payloads, file reads,
or object-traversal gadgets — evaluation of 7*7 is sufficient proof.

Output: severity critical when the expression evaluates; confidence medium without an RCE
demonstration. Note the engine if its error/output fingerprints it.

## injection.xxe

XML external entity (XXE) processing. Severity focus: high.

Active checks: `xxe`.

Goal: Identify endpoints that parse XML (or SVG/SOAP/DOCX/XLSX/RSS) and resolve entities,
enabling file read, SSRF, or denial of service.

Evidence required: an endpoint accepting application/xml, text/xml, or an XML-bearing upload;
behaviour change when a DOCTYPE with an entity is supplied.

Method (non-destructive): POST a document declaring a benign INTERNAL entity only —
`<!DOCTYPE smcp [<!ENTITY smcpx "SMCP_XXE_CANARY">]>` referenced as `&smcpx;`. If
`SMCP_XXE_CANARY` appears expanded in the response, the parser resolves entities. Do NOT use
SYSTEM/external entities, file:// , http:// , or parameter entities — internal expansion is
enough to flag the risk.

Output: severity high when the internal entity expands; confidence low without a controlled
external-fetch confirmation. Recommend disabling DTD/external entities in the parser.

## api.rate-limit

Rate limiting and brute-force protection. Severity focus: high.

Signals: a login, sign-in, auth, reset, OTP or verify address whose response has none of `X-RateLimit-Limit`, `RateLimit-Limit` and `Retry-After`.

Goal: Verify that authentication, password reset, OTP, and other abuse-prone endpoints
enforce server-side rate limiting and account lockout.

Evidence required: presence of X-RateLimit-* or Retry-After response headers on sensitive
endpoints, server response to repeated benign requests.

Constraints: cap test requests to 5 per endpoint; never run brute force.

Output: severity high when no rate-limit signal on /login or /reset; confidence medium
unless multiple requests were actually issued and compared.

## api.mass-assignment

Mass assignment in update endpoints. Severity focus: high.

Goal: Detect REST/update endpoints that accept the full model representation without an
explicit field allowlist (`is_admin`, `tenant_id`, `email_verified`).

Evidence required: PUT/PATCH endpoints with JSON body schemas, forms with hidden fields
that should be server-side.

Constraints: do not submit payloads beyond what was already discovered.

Output: severity high; confidence medium without dynamic verification.

## api.excessive-data-exposure

Excessive data exposure / PII leakage in responses. Severity focus: high.

Goal: Detect API responses that include PII, secrets, internal IDs or other sensitive
fields not needed by the client.

Evidence required: JSON responses returned by discovered endpoints, response shape
including SSN/credit-card patterns, presence of password hashes, internal flags.

Constraints: redact any captured PII before adding to findings; only keep key names + sample shape.

Output: severity high when password hashes or PII are returned; confidence high when the
data is in the captured evidence.

## api.cors

CORS misconfiguration. Severity focus: high.

Signals: `Access-Control-Allow-Origin: *` with `Access-Control-Allow-Credentials: true`, or an allowed origin of `null`.

Goal: Detect overly permissive CORS that combines `Access-Control-Allow-Origin: *` (or
reflected origin) with `Access-Control-Allow-Credentials: true`, or that whitelists null
origin.

Evidence required: preflight and main responses with ACAO/ACAC headers.

Output: severity high when credentials + wildcard; high when null origin allowed;
confidence high when headers were directly captured.

## api.csrf

Cross-Site Request Forgery (CSRF) protection. Severity focus: high.

Signals: a form that is not GET with no field matching `csrf`, `xsrf`, `_token` or `authenticity`.

Goal: Verify state-changing endpoints require a CSRF token, double-submit cookie, or rely
on a SameSite=Strict/Lax session cookie.

Evidence required: discovered forms with method=POST and the presence of a token-shaped
hidden input; Set-Cookie SameSite attribute on session cookies.

Output: severity high when no token AND no SameSite; confidence medium without dynamic test.

## api.open-redirect

Open redirect parameters. Severity focus: medium.

Active checks: `redirect`.

Goal: Detect redirect-driving parameters (`next`, `redirect`, `return_to`, `continue`,
`url`) that accept arbitrary external hosts.

Evidence required: discovered URLs containing such parameters; for each, validate that the
server only redirects to allowlisted destinations.

Constraints: do NOT submit a destination outside the allowlist; flag suspicious shape only.

Output: severity medium; high when combined with OAuth callback paths.

## api.webhook

Webhook receiver signature verification. Severity focus: high.

Goal: For inbound webhook endpoints (Stripe, GitHub, Twilio), verify HMAC signature
validation, timestamp tolerance, replay protection.

Evidence required: discovered endpoints under /webhooks/ or /hooks/; presence of
X-Hub-Signature-256 / Stripe-Signature handling in the response.

Constraints: do NOT POST forged events. Only inspect endpoint shape.

Output: severity high if there is no evidence of signature header validation; confidence medium.

## api.sensitive-data

Sensitive data exposure in responses. Severity focus: high.

Signals: an address with an `api_key`, `token` or `access_token` parameter.

Goal: Identify responses that contain secrets, API keys, JWTs in URLs, AWS credentials,
private keys, or PII in plaintext.

Evidence required: response body fragments matched against well-known secret regexes (AWS,
GitHub, Stripe, Slack); JWT-shaped strings in query strings; password fields returned by APIs.

Constraints: redact captured values to first/last 4 characters before emitting findings.

Output: severity high when secrets are observed; confidence high when regex matches.

## api.cache-poisoning

Cache poisoning risks. Severity focus: medium.

Goal: Identify cacheable responses whose contents depend on uncached request headers
(X-Forwarded-Host, X-Original-URL) — leading to poisoning of shared caches.

Evidence required: Cache-Control / CDN-Cache-Control headers, Vary header, presence of
request-header reflection.

Constraints: do NOT submit poisoning payloads against shared caches; flag suspicious Vary
configurations only.

Output: severity medium; confidence low without dynamic verification.

## api.deserialization

Insecure deserialization. Severity focus: critical.

Goal: Identify endpoints that deserialize untrusted input (Java ObjectInputStream, Ruby
Marshal, Python pickle, .NET BinaryFormatter).

Evidence required: discovered content-types `application/x-java-serialized-object`,
`application/x-python-pickle`; cookie values that decode as serialized objects.

Constraints: NEVER submit gadget chains; only flag presence of risky deserialization formats.

Output: severity critical; confidence high only when a vulnerable format is directly observed.

## api.graphql

GraphQL abuse (introspection, auth, batching). Severity focus: medium.

Signals: an address containing `graphql`.

Goal: Assess a GraphQL endpoint for the GraphQL-specific weaknesses that REST checks miss:
1. Introspection enabled in production (hands attackers the full schema/attack map).
2. Field-level authorization gaps — a query returning data the role should not see.
3. Query batching / aliasing used to bypass rate limits or brute-force (e.g. login aliased 100x).
4. Deeply nested / recursive queries enabling DoS (no depth/complexity limit).
5. Mutations exposed without auth, or sensitive args (role, isAdmin) accepted (mass assignment).

Evidence required: a /graphql (or /graphiql/api/graphql) endpoint; a successful introspection
response; per-role differential on the same query if accounts are available.

Method (non-destructive): send the minimal introspection query
`{__schema{queryType{name} types{name}}}`. Read the schema to enumerate queries/mutations, then
reason about which should be auth-gated. Do NOT run destructive mutations or huge nested queries.

Output: severity medium for introspection-in-prod; high for an unauthenticated sensitive query/
mutation; confidence high when proven against evidence.

## api.web-cache-deception

Web cache deception / poisoning. Severity focus: high.

Goal: Detect whether a CDN/reverse-proxy cache can be tricked into storing authenticated,
user-specific responses (cache deception) or whether unkeyed inputs can poison shared cache
entries (cache poisoning).

Evidence required: Cache-Control / Age / X-Cache / CF-Cache-Status / Vary headers on responses;
behaviour of an authenticated page when a static-looking suffix is appended.

Cache deception (non-destructive): request a sensitive authenticated page with an appended
path segment or extension that the cache treats as static — e.g. `/account/profile.css`,
`/account/profile/smcp.js`, `;.css`. If the app still returns the private content AND a cache
header indicates it was/edge-cached (Age>0, X-Cache: HIT, CF-Cache-Status: HIT), an attacker can
capture another user's response from the shared cache.

Cache poisoning: identify unkeyed inputs (X-Forwarded-Host, X-Forwarded-Scheme, custom headers)
that influence the response but are not part of the cache key; reflected unkeyed input that is
then served to other users is poisoning. Do NOT persist harmful content — detection only.

Output: severity high on a confirmed deception/poisoning; medium when the cache reflects but
impact is unproven; confidence per the strength of the cache-hit evidence.

## business-logic.payment-abuse

Payment / checkout flow abuse. Severity focus: critical.

Goal: Detect checkout flows that trust client-supplied price, currency, quantity, or
discount fields, or that allow re-using payment intents across orders.

Evidence required: checkout/order POST bodies inferred from forms or scripts, response
fields containing `amount`, `price`, `currency`, `payment_intent_id`.

Constraints: NEVER place real test charges except against an explicit Stripe/Adyen test
mode in localhost/staging; cap to 1 test order per scan; never alter live payment intents.

Output: severity critical when price/currency are client-controlled; confidence high only
when a test order was placed and a tampered field was honored.

## business-logic.coupon-abuse

Coupon / promo code abuse. Severity focus: high.

Goal: Verify that coupon stacking, single-use enforcement and per-account limits are
enforced server-side, not just in the UI.

Evidence required: coupon redemption endpoint, response shape, presence of server-side
usage counter.

Constraints: at most 2 redemption attempts; never abuse production discount codes.

Output: severity high for client-side-only limits; confidence medium without dynamic test.

## business-logic.workflow-bypass

Multi-step workflow / state transition bypass. Severity focus: high.

Goal: Detect endpoints that allow skipping required prior steps (KYC -> withdraw, signup
-> verify-email -> purchase) by calling the final step directly.

Evidence required: enumerated step endpoints, whether the final step rejects when prior
state is missing.

Constraints: never bypass on production tenants; never withdraw funds; read-only probing.

Output: severity high; confidence high only with dynamic state-skip evidence.

## business-logic.race-condition

TOCTOU / race-condition risks. Severity focus: high.

Goal: Identify endpoints performing non-atomic check-then-act sequences (gift card
redemption, balance deduction, voucher use, friend invites).

Evidence required: endpoint list and HTTP verbs; response shape indicating a balance,
token, or counter.

Constraints: cap any concurrency tests to 3 parallel requests; only against localhost/
staging; never against payment endpoints in production.

Output: severity high; confidence high only with reproduced race; otherwise medium.

## files.upload

File upload validation. Severity focus: high.

Goal: Verify upload endpoints validate content-type AND magic bytes, enforce size limits,
strip metadata, store outside the web root, and rename to non-guessable identifiers.

Evidence required: discovered <input type=file> forms, upload endpoint, response Location
header on success, served Content-Type on retrieval.

Constraints: do NOT upload binaries; document the gaps based on the discovered form only.

Output: severity high; confidence medium without a real upload.

## files.insecure-access

Insecure direct file access. Severity focus: high.

Goal: Detect static file serving over user IDs (e.g. /uploads/<userId>/avatar.png) without
an authorization check, and missing cache-control on sensitive files.

Evidence required: page links to /uploads, /files, /downloads with predictable shapes;
response headers on a sample fetch.

Constraints: only fetch already-discovered URLs.

Output: severity high if private documents are world-readable; confidence medium without dynamic check.

## config.env-leak

Environment / config file leakage. Severity focus: critical.

Signals: a 2xx from `/.env`, `/.env.local`, `/.git/config`, `/.git/HEAD`, `/config.json`, `/composer.lock`, `/package.json`, `/swagger.json` or `/openapi.json`.

Goal: Detect publicly accessible config files (.env, .git/config, dotfiles, lockfiles)
that may leak secrets or dependency information.

Evidence required: GETs against well-known sensitive paths; response status and any
matched secret-shaped strings (key=value).

Constraints: only fetch the listed paths once each. Redact captured secrets before storing.

## config.debug-endpoint

Exposed debug / introspection endpoints. Severity focus: high.

Signals: a 2xx from `/debug`, `/__debug__`, `/actuator`, `/actuator/env`, `/health`, `/metrics`, `/phpinfo.php` or `/server-status`.

Goal: Detect debug/introspection endpoints (Spring actuator, Django debug toolbar, Flask
debugger, phpinfo) that should not be reachable outside the cluster.

Evidence required: status of well-known paths; response body indicators ("Werkzeug",
"WhiteLabel", "phpinfo", "Bean").

Constraints: only fetch the listed paths once each.

## config.security-headers

Security response headers. Severity focus: medium.

Signals: an HTML page missing any header the goal names.

Goal: Audit response headers for HSTS, X-Content-Type-Options, X-Frame-Options,
Referrer-Policy and CSP. Report each missing header per response.

Evidence required: response headers from the root page and at least one HTML deeper page.

Output: severity per header; confidence high.

## config.error-leakage

Stack trace and server banner leakage. Severity focus: medium.

Signals: a `Server` header with a version number, or any `X-Powered-By` header.

Goal: Detect responses that leak server banners, framework versions, or stack traces.

Evidence required: Server / X-Powered-By headers; 5xx response bodies if any were captured.

Output: severity medium; confidence high when headers were directly captured.

## headers.clickjacking

Clickjacking / framing protection. Severity focus: medium.

Signals: an HTML page with neither `X-Frame-Options` nor CSP `frame-ancestors`.

Goal: Determine whether HTML pages can be framed by a third-party origin, enabling clickjacking
(UI redress) attacks against authenticated actions.

Evidence required: response headers for HTML pages — specifically X-Frame-Options and the CSP
`frame-ancestors` directive.

A page is protected if it sends X-Frame-Options: DENY/SAMEORIGIN OR a CSP with a restrictive
`frame-ancestors`. Sensitive, state-changing, or authenticated pages (login, account, admin,
payment) are the highest priority.

Output: severity medium when an authenticated/sensitive page lacks both protections; low for
a public marketing page; confidence high (header presence is deterministic).

## configuration.secret-scanning

Leaked secrets / credentials in client-reachable content. Severity focus: high.

Signals: `AKIA` + 16 characters, `AIza` + 35, `xox[baprs]-`, `sk_live_`, `gh[pousr]_` + 36, a `PRIVATE KEY` block, or a `token`, `secret` or `api_key` parameter with 12 or more characters.

Goal: Find secrets exposed to the client — API keys, tokens, private keys, DB connection
strings — embedded in HTML, inline scripts, JS bundles, JSON responses, source maps,
comments, or query strings.

Evidence required: response/JS-bundle bodies; discovered endpoint URLs; any *.map source maps;
config-ish files surfaced by content discovery (.env, config.json, etc).

Method: scan reachable content for provider-prefixed key formats (AKIA…, AIza…, sk_live_…,
gh[pousr]_…), private-key PEM blocks, and `?api_key=`/`?token=` query parameters. For any hit,
do NOT use the credential — report it and recommend immediate rotation.

Output: severity high (critical if a live cloud/payment key), confidence high on a format match;
note where it was found so it can be rotated and removed from client-reachable code.

## infrastructure.dependency-risk

Exposed dependency / version metadata. Severity focus: medium.

Signals: a 200 from `/package.json`, `/composer.json`, `/Gemfile.lock` or `/yarn.lock`.

Goal: Detect public exposure of package.json, composer.json, gemfile.lock or other
dependency manifests that disclose exact versions.

Evidence required: 2xx responses to common dependency manifest paths.

Output: severity medium; confidence high when directly fetched.

## infrastructure.cloud-storage-exposure

Exposed cloud storage (S3/GCS/Azure Blob) buckets, objects & presigned URLs. Severity focus: high.

Signals: a storage host named below, `*.backblazeb2.com`, or a signed address (`X-Amz-Signature`, `X-Amz-Credential`, `X-Goog-Signature`, Azure `sig=` with `se`, `sp` or `sv`) in any body, link or response header.

Goal: Find data leakage through cloud object storage — public/listable buckets, world-readable
objects holding sensitive data, and presigned/SAS URLs that have leaked into client-reachable
content. This is one of the most common breach vectors for data-heavy apps.

Evidence required: JSON/HTML response bodies, OpenAPI/Swagger spec, JS bundles, redirect
`Location` headers, CDN/asset config, and any discovered endpoint URLs. Look for storage hosts:
s3*.amazonaws.com / <bucket>.s3.*.amazonaws.com / s3://, storage.googleapis.com / gs://,
*.blob.core.windows.net, *.digitaloceanspaces.com, *.r2.cloudflarestorage.com.

Method (NON-DESTRUCTIVE, stay in scope):
1. Extract every bucket and object URL referenced anywhere in reachable content; record the
   provider and bucket name.
2. For presigned/SAS URLs (X-Amz-Signature, X-Goog-Signature, Azure sig=) note the expiry
   (X-Amz-Expires / se=) — a long-lived signed URL handed to the client is a credential leak.
3. Assess public exposure ONLY within the authorized target. If the bucket lives on a different host
   outside it, do NOT fetch it — report the bucket name and recommend the
   owner verify with an unauthenticated `aws s3 ls s3://<bucket> --no-sign-request` (or provider
   equivalent). NEVER use leaked credentials and never attempt anonymous writes.
4. If an object URL is in-scope and returns data without auth, confirm whether it holds PII/PHI
   or other sensitive data — that is a confirmed data leak.

Output: critical when a public bucket/object exposes sensitive data or a live write-capable
credential leaks; high for a leaked presigned URL or a confirmed world-readable private object;
medium for a disclosed bucket name whose ACL could not be verified in scope. Confidence high only
on observed evidence (HTTP response, listing XML); medium/low when reasoning from a URL alone.

## multi-tenant.isolation

Multi-tenant data isolation. Severity focus: critical.

Goal: Verify that the server derives tenant scope from the authenticated principal.

Evidence required: at least two principals in different tenants, the same object request for
each principal, and a comparison of returned data.

Constraints: use read operations only. Never mutate cross-tenant data.

Coverage: needs the account comparison in `SKILL.md`, step 6. One account's evidence supports no finding.

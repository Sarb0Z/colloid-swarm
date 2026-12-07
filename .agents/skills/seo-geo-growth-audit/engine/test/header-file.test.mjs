// @ts-check
import { test } from "node:test";
import assert from "node:assert/strict";
import { createServer } from "node:http";
import { mkdirSync, readFileSync, readdirSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { serve } from "./serve.mjs";
import { SCRIPTS, node, tmp } from "./helpers.mjs";
import { readHeaderFile } from "../skills/seo-supervisor/scripts/crawl/fetch.mjs";

const BASIC = "Basic " + Buffer.from("user:s3cret-pass").toString("base64");
const TOKEN = "tok_9f8e7d6c5b4a";
const page = (title, body = "") =>
  `<!doctype html><html lang="en"><head><meta charset="utf-8"><title>${title}</title></head><body><main><h1>${title}</h1><p>${body}</p></main></body></html>`;

test("a header file is read as Name: value lines, and a bad line is named without its value", () => {
  assert.deepEqual(readHeaderFile(`# staging\n\nAuthorization: ${BASIC}\r\nX-Staging-Token:   ${TOKEN}  \n`), {
    authorization: BASIC,
    "x-staging-token": TOKEN,
  });
  for (const [text, re] of [
    [`Authorization ${BASIC}`, /^line 1 isn't a "Name: value" header$/],
    [`X-Token: ${TOKEN}\nBad Name: ${TOKEN}`, /^line 2 isn't/],
    ["X-Empty:", /^line 1 isn't/],
    [`User-Agent: ${TOKEN}`, /^line 1 sets User-Agent, which the crawler sets itself$/],
    ["# only a comment\n", /no headers/],
  ])
    assert.throws(
      () => readHeaderFile(text),
      e => re.test(e.message) && !e.message.includes(TOKEN) && !e.message.includes(BASIC),
      text,
    );
  // Shopify's crawler signature (RFC 9421 Signature-Input) carries its expiry as a Unix time.
  const shopify = expires =>
    `Signature-Input: sig1=("@authority" "signature-agent");created=1764000000;keyid="k1";expires=${expires}\nSignature: sig1=:YWJjZGVmZ2hpams=:\nSignature-Agent: "https://shopify.com"`;
  const now = Date.parse("2026-11-25T12:00:00Z");
  assert.equal(readHeaderFile(shopify(now / 1000 + 3600), now)["signature-agent"], '"https://shopify.com"');
  assert.throws(() => readHeaderFile(shopify(now / 1000 - 60), now), /expired on 2026-11-25.*Crawler access/);
});

test("the headers go only to the crawled origin, and never into the crawl's files or output", async () => {
  const seen = [];
  const other = createServer((req, res) => {
    seen.push(req.headers);
    res.writeHead(200, { "Content-Type": "text/html; charset=utf-8" }).end(page("Elsewhere"));
  });
  await new Promise(ok => other.listen(0, "127.0.0.1", () => ok(undefined)));
  const elsewhere = `http://127.0.0.1:${/** @type {any} */ (other.address()).port}/landing/`;
  const dir = tmp(),
    out = join(tmp(), "crawl.json"),
    headerFile = join(tmp(), "headers.txt");
  for (const [p, html] of Object.entries({
    "/": page("Home", '<a href="/echo/">Echo</a> <a href="/go/">Go</a>'),
    // A staging page that prints the request's token, as debug pages do.
    "/echo/": page(`Token ${TOKEN}`, `Your token is ${TOKEN}. Auth: ${BASIC}`),
  })) {
    mkdirSync(join(dir, p), { recursive: true });
    writeFileSync(join(dir, p, "index.html"), html);
  }
  writeFileSync(headerFile, `Authorization: ${BASIC}\nX-Staging-Token: ${TOKEN}\n`);
  let refused = 0;
  const site = await serve(dir, {
    before: (req, res) => {
      if (req.url === "/go/") {
        res.writeHead(302, { Location: elsewhere }).end();
        return true;
      }
      if (req.headers.authorization === BASIC && req.headers["x-staging-token"] === TOKEN) return false;
      refused++;
      res.writeHead(401, { "WWW-Authenticate": 'Basic realm="staging"' }).end();
      return true;
    },
  });
  let stdout;
  try {
    ({ stdout } = await node([
      join(SCRIPTS, "seo-crawl.mjs"),
      "--url",
      site.url,
      "--header-file",
      headerFile,
      "--out",
      out,
    ]));
  } finally {
    await site.close();
    await new Promise(ok => other.close(ok));
  }
  const crawl = readFileSync(out, "utf8");
  assert.equal(refused, 0, "every request to the site carried the headers");
  assert.ok(JSON.parse(crawl).pages.some(p => p.url.endsWith("/echo/") && p.status === 200));
  assert.ok(seen.length > 0, "the redirect to another origin was followed");
  for (const h of seen) assert.ok(!h.authorization && !h["x-staging-token"], "no headers off the crawled origin");
  const words = readdirSync(join(out, "..")).filter(f => f.endsWith(".words.json"));
  for (const text of [crawl, stdout, ...words.map(f => readFileSync(join(out, "..", f), "utf8"))])
    for (const secret of [TOKEN, BASIC.slice(6)]) assert.ok(!text.includes(secret), `${secret} leaked`);
  assert.match(crawl, /Token \[hidden\]/);
  assert.match(crawl, /--header-file headers \(authorization, x-staging-token\)/);
});

test("--header-file refuses a plain http:// site that isn't this computer, before any request", async () => {
  const headerFile = join(tmp(), "headers.txt");
  writeFileSync(headerFile, `X-Staging-Token: ${TOKEN}\n`);
  const e = await node([
    join(SCRIPTS, "seo-crawl.mjs"),
    "--url",
    "http://staging.example.com",
    "--header-file",
    headerFile,
    "--out",
    join(tmp(), "crawl.json"),
  ]).catch(x => x);
  assert.equal(e.code, 2);
  assert.match(e.stderr, /--header-file sends its headers only over https:\/\//);
  assert.doesNotMatch(e.stderr, new RegExp(TOKEN));
  const bad = join(tmp(), "bad.txt");
  writeFileSync(bad, `X-Staging-Token ${TOKEN}\n`);
  const b = await node([
    join(SCRIPTS, "seo-crawl.mjs"),
    "--url",
    "https://staging.example.com",
    "--header-file",
    bad,
  ]).catch(x => x);
  assert.equal(b.code, 2);
  assert.match(b.stderr, /--header-file: line 1 isn't a "Name: value" header/);
  assert.doesNotMatch(b.stderr, new RegExp(TOKEN));
});

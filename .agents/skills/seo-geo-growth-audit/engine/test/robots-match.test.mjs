// robots.txt path matching, checked against the examples in Google's robots.txt specification.
// https://developers.google.com/crawling/docs/robots-txt/robots-txt-spec#url-matching-based-on-path-values
import { test } from "node:test";
import assert from "node:assert/strict";
import { allowedBy } from "../skills/seo-supervisor/scripts/lib/robots.mjs";

const blocks = (rule, path) => !allowedBy({ rules: [{ allow: false, path: rule }] }, path);

test("robots matching: Google's path examples", () => {
  const table = {
    "/": [["/", "/anything/deep.html"], []],
    "/*": [["/", "/x"], []],
    "/$": [["/"], ["/page.htm"]],
    "/fish": [
      ["/fish", "/fish.html", "/fish/salmon.html", "/fishheads", "/fishheads/yummy.html", "/fish.php?id=anything"],
      ["/Fish.asp", "/catfish", "/?id=fish", "/desert/fish"],
    ],
    "/fish*": [
      ["/fish", "/fish.html", "/fishheads/yummy.html"],
      ["/Fish.asp", "/catfish"],
    ],
    "/fish/": [
      ["/fish/", "/fish/?id=anything", "/fish/salmon.htm"],
      ["/fish", "/fish.html", "/animals/fish/", "/Fish/Salmon.asp"],
    ],
    "/*.php": [
      ["/index.php", "/folder/filename.php?parameters", "/folder/any.php.file.html", "/filename.php/"],
      ["/", "/windows.PHP"],
    ],
    "/*.php$": [
      ["/filename.php", "/folder/filename.php"],
      ["/filename.php?parameters", "/filename.php/", "/filename.php5", "/windows.PHP"],
    ],
    "/fish*.php": [["/fish.php", "/fishheads/catfish.php?parameters"], ["/Fish.PHP"]],
  };
  for (const [rule, [yes, no]] of Object.entries(table)) {
    for (const p of yes) assert.ok(blocks(rule, p), `${rule} matches ${p}`);
    for (const p of no) assert.ok(!blocks(rule, p), `${rule} doesn't match ${p}`);
  }
});

test("robots matching: the longest rule wins and a tie goes to allow, as Google's precedence examples say", () => {
  const g = rules => ({ rules: rules.map(([allow, path]) => ({ allow, path })) });
  assert.equal(
    allowedBy(
      g([
        [true, "/p"],
        [false, "/"],
      ]),
      "/page",
    ),
    true,
  );
  assert.equal(
    allowedBy(
      g([
        [true, "/folder"],
        [false, "/folder"],
      ]),
      "/folder/page",
    ),
    true,
  );
  assert.equal(
    allowedBy(
      g([
        [true, "/page"],
        [false, "/*.htm"],
      ]),
      "/page.htm",
    ),
    false,
  );
  assert.equal(
    allowedBy(
      g([
        [true, "/$"],
        [false, "/"],
      ]),
      "/",
    ),
    true,
  );
  assert.equal(
    allowedBy(
      g([
        [true, "/$"],
        [false, "/"],
      ]),
      "/page.htm",
    ),
    false,
  );
});

test("robots matching: a rule full of wildcards can't stall the crawl", () => {
  const rule = "/" + "a*".repeat(40) + "b",
    path = "/" + "a".repeat(4000);
  const t = performance.now();
  assert.equal(blocks(rule, path), false);
  assert.ok(performance.now() - t < 200, "linear enough for a hostile robots.txt");
});

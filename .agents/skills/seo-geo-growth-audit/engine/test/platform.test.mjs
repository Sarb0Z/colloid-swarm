// Which website builder a site runs on, from its real tags and headers: a guess the owner confirms before the fix kit
// shows that builder's steps. Only WordPress documents its marker; the rest are widely seen ones.
import { test } from "node:test";
import assert from "node:assert/strict";
import { platformOf } from "../skills/seo-supervisor/scripts/checks/platform.mjs";

const H = (o = {}) => new Headers(o);

test("platform: each builder by its marker, with the SEO plugin on WordPress", () => {
  assert.deepEqual(platformOf('<link rel="https://api.w.org/" href="https://x.com/wp-json/">', H()), {
    name: "WordPress",
  });
  assert.deepEqual(platformOf("<p>hi</p>", H({ link: '<https://x.com/wp-json/>; rel="https://api.w.org/"' })), {
    name: "WordPress",
  });
  assert.deepEqual(
    platformOf(
      '<script type="application/ld+json" class="yoast-schema-graph">{}</script><script src="/wp-content/x.js"></script>',
      H(),
    ),
    { name: "WordPress", plugin: "Yoast SEO" },
  );
  assert.deepEqual(
    platformOf(
      '<meta name="generator" content="WordPress 6.8"><script class="rank-math-schema" type="application/ld+json">{}</script>',
      H(),
    ),
    { name: "WordPress", plugin: "Rank Math" },
  );
  assert.deepEqual(platformOf("<p>shop</p>", H({ "x-shopid": "123" })), { name: "Shopify" });
  assert.deepEqual(platformOf('<script src="https://cdn.shopify.com/s/files/a.js"></script>', H()), {
    name: "Shopify",
  });
  assert.deepEqual(platformOf('<meta name="generator" content="Wix.com Website Builder">', H()), { name: "Wix" });
  assert.deepEqual(platformOf('<img src="https://static1.squarespace.com/static/a.jpg">', H()), {
    name: "Squarespace",
  });
  assert.deepEqual(platformOf('<html data-wf-site="abc" data-wf-page="def"><body></body></html>', H()), {
    name: "Webflow",
  });
});

test("platform: no guess from comments, text, look-alike hosts or two builders' assets alike", () => {
  assert.equal(platformOf("<!-- <script src='/wp-content/a.js'></script> --><p>We moved off WordPress</p>", H()), null);
  assert.equal(platformOf('<script src="https://cdn.shopify.com.evil.example/a.js"></script>', H()), null);
  assert.equal(
    platformOf('<a href="https://www.shopify.com/">Built with Shopify</a>', H()),
    null,
    "a link isn't an asset",
  );
  assert.equal(
    platformOf('<script src="/wp-content/a.js"></script><script src="https://cdn.shopify.com/b.js"></script>', H()),
    null,
    "a WordPress site with a Shopify buy button: unclear, so no guess",
  );
  assert.equal(platformOf("<p>hello</p>", H({ server: "LiteSpeed" })), null, "a server isn't a builder");
});

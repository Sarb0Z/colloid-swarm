import assert from 'node:assert/strict';
import { describe, it } from 'node:test';
import { isDeepStrictEqual } from 'node:util';
import { canonicalUrl, extractArticle } from '../core/readable.ts';
import { decode, isBinary } from '../core/http-client.ts';

const body = 'Sentences long enough to clear the Readability character threshold. '.repeat(12);
const page = (extra = '') => `<!doctype html><html lang="en"><head><title>A Title</title>${extra}</head>
<body><article><h1>A Title</h1><p>${body}</p><p><a href="/next">next</a></p>
<p><img src="fig/one.png"></p></article></body></html>`;

describe('extractArticle', () => {
  it('extracts title and body text', () => {
    const article = extractArticle(page(), 'https://example.com/dir/post.html');
    assert.notEqual(article, null);
    assert.equal(article?.title, 'A Title');
    assert.equal(article?.text.includes('Readability character threshold'), true);
    assert.ok(article?.length > 100);
  });

  it('returns absolute links resolved against the fetched URL', () => {
    // linkedom leaves baseURI null, so Readability emits the raw relative href
    // unless <base> is injected first — the caller would get "/next", which it
    // cannot follow.
    const article = extractArticle(page(), 'https://example.com/dir/post.html');
    assert.ok(article?.links.some((entry) => isDeepStrictEqual(entry, { text: 'next', url: 'https://example.com/next' })));
  });

  it('honours a document that already declares a base', () => {
    const article = extractArticle(
      page('<base href="https://cdn.example.org/">'),
      'https://example.com/dir/post.html',
    );
    assert.ok(article?.links.some((entry) => isDeepStrictEqual(entry, { text: 'next', url: 'https://cdn.example.org/next' })));
  });

  it('drops in-page, javascript and mailto anchors', () => {
    const html = `<html><head></head><body><article><p>${body}</p>
      <a href="#top">top</a><a href="javascript:void(0)">js</a>
      <a href="mailto:x@example.com">mail</a><a href="/keep">keep</a></article></body></html>`;
    const links = extractArticle(html, 'https://example.com/')?.links ?? [];
    assert.deepEqual(links.map((link) => link.url), ['https://example.com/keep']);
  });

  it('returns null when there is nothing to extract', () => {
    assert.equal(extractArticle('', 'https://example.com/'), null);
  });

  it('yields near-empty text for a page that is only navigation', () => {
    // Readability is lenient and still returns a result here rather than null,
    // so the caller distinguishes prose from chrome by length, not by null.
    const article = extractArticle('<html><body><nav>x</nav></body></html>', 'https://example.com/');
    assert.ok((article?.length ?? 0) < 10);
  });

  it('survives a document with no head', () => {
    const article = extractArticle(`<article><p>${body}</p></article>`, 'https://example.com/x');
    assert.equal(article?.text.includes('Readability'), true);
  });
});

describe('canonicalUrl', () => {
  it('resolves a relative canonical link', () => {
    const html = '<html><head><link rel="canonical" href="/real/page"></head><body></body></html>';
    assert.equal(canonicalUrl(html, 'https://example.com/dir/x'), 'https://example.com/real/page');
  });

  it('returns null when absent', () => {
    assert.equal(canonicalUrl('<html></html>', 'https://example.com/'), null);
  });
});

describe('decode', () => {
  it('uses the charset the server declared', () => {
    const bytes = Buffer.from([0xa9, 0x62, 0x63]); // © b c in latin1
    assert.equal(decode(bytes, 'text/html; charset=iso-8859-1'), '©bc');
  });

  it('falls back to the document meta charset', () => {
    const bytes = Buffer.concat([
      Buffer.from('<html><head><meta charset="iso-8859-1"></head><body>', 'latin1'),
      Buffer.from([0xa9]),
    ]);
    assert.equal(decode(bytes, 'text/html').includes('©'), true);
  });

  it('defaults to utf-8 and never throws on a bogus charset', () => {
    assert.equal(decode(Buffer.from('hi', 'utf8'), 'text/html; charset=not-a-charset'), 'hi');
  });
});

describe('isBinary', () => {
  for (const type of ['application/pdf', 'image/png', 'application/octet-stream'] as const) {
    it(`flags ${type}`, () => {
      assert.equal(isBinary(type), true);
    });
  }
  for (const type of ['text/html; charset=utf-8', 'application/json'] as const) {
    it(`passes ${type}`, () => {
      assert.equal(isBinary(type), false);
    });
  }
});

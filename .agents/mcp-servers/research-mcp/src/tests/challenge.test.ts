import assert from 'node:assert/strict';
import { describe, it } from 'node:test';
import { detectChallenge } from '../core/challenge.ts';
import { FetchError } from '../core/http-client.ts';
import { classifyFailure } from '../mcp/tools/fetch-readable.tool.ts';

describe('detectChallenge', () => {
  it('recognises a Cloudflare interstitial', () => {
    const body = '<html><head><title>Just a moment...</title></head><body>'
      + '<p>Checking your browser before accessing the site.</p></body></html>';
    assert.ok(detectChallenge(body));
  });

  it('recognises a human-verification wall', () => {
    assert.ok(detectChallenge('<h1>Verify you are human</h1>'));
    assert.ok(detectChallenge('Please complete the security check to continue'));
  });

  it('recognises the script-and-cookie demand', () => {
    assert.ok(detectChallenge('Enable JavaScript and cookies to continue'));
  });

  it('names the signal that fired, so "blocked" is actionable', () => {
    assert.equal(detectChallenge('Just a moment, please'), 'just a moment');
  });

  it('passes an ordinary page through', () => {
    const body = '<html><body><h1>Senior Backend Engineer</h1>'
      + '<p>We are hiring. Apply below.</p></body></html>';
    assert.equal(detectChallenge(body), null);
  });

  it('does not fire on an article that merely discusses bot protection', () => {
    // The phrase appears, but far past the head an interstitial would put it in.
    const body = `<html><body><article>${'Filler prose about web scraping. '.repeat(400)}`
      + 'Cloudflare will ask you to verify you are human.</article></body></html>';
    assert.equal(detectChallenge(body), null);
  });

  it('handles empty input', () => {
    assert.equal(detectChallenge(''), null);
  });

  it('leaves a full-sized document alone even when the phrase is in its head', () => {
    // A challenge page carries no content. A large document that uses the same
    // words is an article about them, and discarding it is the same silent loss
    // in the opposite direction.
    const head = '<html><head><title>Just a moment: a history of the captcha</title></head><body>';
    const body = `${head}${'Real article prose about bot protection. '.repeat(3_000)}</body></html>`;
    assert.ok(body.length > 64_000);
    assert.equal(detectChallenge(body), null);
  });

  it('still fires on a small page carrying the phrase', () => {
    assert.ok(detectChallenge('<html><head><title>Just a moment...</title></head></html>'));
  });
});

describe('classifyFailure', () => {
  const http = (status: number) => new FetchError(`HTTP ${status}`, 'http', status);

  it('separates being refused from the page being gone', () => {
    // The distinction job-tracker documents at length: conflating these recorded
    // a throttled board as expired and then skipped it indefinitely.
    assert.equal(classifyFailure(http(403)), 'blocked');
    assert.equal(classifyFailure(http(429)), 'blocked');
    assert.equal(classifyFailure(http(503)), 'blocked');
    assert.equal(classifyFailure(http(404)), 'not_found');
    assert.equal(classifyFailure(http(410)), 'not_found');
  });

  it('keeps other server errors apart from a block', () => {
    assert.equal(classifyFailure(http(500)), 'server_error');
    assert.equal(classifyFailure(http(502)), 'server_error');
  });

  it('classifies remaining client errors', () => {
    assert.equal(classifyFailure(http(400)), 'client_error');
    assert.equal(classifyFailure(http(401)), 'client_error');
  });

  it('separates a timeout from another transport failure', () => {
    assert.equal(classifyFailure(new FetchError('Timed out after 20000ms', 'network')), 'timeout');
    assert.equal(classifyFailure(new FetchError('socket hang up', 'network')), 'network');
  });

  it('classifies a policy refusal and a size refusal', () => {
    assert.equal(classifyFailure(new FetchError('non-public address', 'policy')), 'policy');
    assert.equal(classifyFailure(new FetchError('too large', 'size')), 'size');
  });

  it('treats an exhausted time budget as a timeout, not a bad request', () => {
    // The doc-comment tells a caller that `client_error` is never worth
    // retrying. A page that was merely slow must not land there.
    assert.equal(classifyFailure(new FetchError('Exceeded the 120000ms budget', 'budget')), 'timeout');
  });

  it('does not file a redirect loop as a bad request either', () => {
    assert.equal(classifyFailure(new FetchError('Redirect loop', 'http')), 'network');
    assert.equal(classifyFailure(new FetchError('Exceeded 5 redirects', 'http')), 'network');
  });
});

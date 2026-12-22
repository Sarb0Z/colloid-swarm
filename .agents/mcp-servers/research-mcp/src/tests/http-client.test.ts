import { PassThrough } from 'node:stream';
import type { IncomingHttpHeaders, IncomingMessage } from 'node:http';
import assert from 'node:assert/strict';
import { describe, it } from 'node:test';
import type { RuntimeConfig } from '../config/env.ts';
import type { Resolver } from '../core/url-policy.ts';
import {
  FetchError,
  HttpClient,
  isRetryableStatus,
  parseRetryAfterMs,
} from '../core/http-client.ts';

const config = (overrides: Partial<RuntimeConfig> = {}): RuntimeConfig => ({
  contactEmail: null,
  userAgent: 'test',
  requestTimeoutMs: 1_000,
  maxBodyBytes: 1_024 * 1_024,
  maxRedirects: 3,
  minHostIntervalMs: 0,
  retries: 2,
  // Zero delays keep the suite fast; the loop's shape is what is under test,
  // not the wall time it sleeps for.
  retryBaseDelayMs: 0,
  retryMaxDelayMs: 0,
  fetchBudgetMs: 60_000,
  ...overrides,
});

// A routable address: the documentation ranges (203.0.113.0/24 and friends) are
// reserved, and the policy rejects them before the transport is ever reached.
const publicResolver: Resolver = async () => [{ address: '93.184.216.34', family: 4 }];

/** A response object shaped like the one `http.request` yields to its callback. */
function reply(status: number, body = '', headers: IncomingHttpHeaders = {}): IncomingMessage {
  const stream = new PassThrough() as PassThrough & { statusCode: number; headers: IncomingHttpHeaders };
  stream.statusCode = status;
  stream.headers = { 'content-type': 'text/plain', ...headers };
  setImmediate(() => stream.end(body));
  return stream as unknown as IncomingMessage;
}

type Step = IncomingMessage | Error;

/** Drives the retry loop off a scripted queue instead of a socket. */
class ScriptedClient extends HttpClient {
  readonly requested: string[] = [];
  private readonly steps: Step[];

  constructor(steps: Step[], runtime: RuntimeConfig = config()) {
    super(runtime, publicResolver);
    this.steps = steps;
  }

  /** Every delay the policy chose, in order, without spending the wall time. */
  readonly slept: number[] = [];

  protected override send(url: URL): Promise<IncomingMessage> {
    this.requested.push(url.toString());
    const step = this.steps.shift();
    if (!step) throw new Error('ScriptedClient ran out of scripted responses');
    return step instanceof Error ? Promise.reject(step) : Promise.resolve(step);
  }

  protected override sleep(ms: number): Promise<void> {
    this.slept.push(ms);
    return Promise.resolve();
  }
}

describe('parseRetryAfterMs', () => {
  it('reads a delta in seconds', () => {
    assert.equal(parseRetryAfterMs('120'), 120_000);
  });

  it('reads an HTTP date as a delta from now', () => {
    const now = Date.parse('2026-01-01T00:00:00Z');
    assert.equal(parseRetryAfterMs('Thu, 01 Jan 2026 00:00:30 GMT', now), 30_000);
  });

  it('floors a date already in the past at zero rather than going negative', () => {
    const now = Date.parse('2026-01-01T00:01:00Z');
    assert.equal(parseRetryAfterMs('Thu, 01 Jan 2026 00:00:00 GMT', now), 0);
  });

  it('returns null when absent or unparseable', () => {
    assert.equal(parseRetryAfterMs(undefined), null);
    assert.equal(parseRetryAfterMs('soon'), null);
  });
});

describe('isRetryableStatus', () => {
  it('retries a 429 and any 5xx', () => {
    assert.equal(isRetryableStatus(429), true);
    assert.equal(isRetryableStatus(500), true);
    assert.equal(isRetryableStatus(503), true);
  });

  it('does not retry a 4xx that is the request being rejected', () => {
    assert.equal(isRetryableStatus(403), false);
    assert.equal(isRetryableStatus(404), false);
  });
});

describe('HttpClient retry', () => {
  it('recovers a 503 on a later attempt', async () => {
    const client = new ScriptedClient([reply(503, 'busy'), reply(200, 'archived page')]);
    const result = await client.fetch('https://example.com/doc');
    assert.equal(result.status, 200);
    assert.equal(result.text, 'archived page');
    assert.equal(client.requested.length, 2);
  });

  it('recovers a transport failure such as a timeout', async () => {
    const client = new ScriptedClient([
      new FetchError('Timed out after 1000ms', 'network'),
      reply(200, 'ok'),
    ]);
    assert.partialDeepStrictEqual(await client.fetch('https://example.com/doc'), { text: 'ok' });
    assert.equal(client.requested.length, 2);
  });

  it('honours Retry-After on a 429', async () => {
    const client = new ScriptedClient([
      reply(429, 'slow down', { 'retry-after': '0' }),
      reply(200, 'ok'),
    ]);
    assert.partialDeepStrictEqual(await client.fetch('https://example.com/doc'), { status: 200 });
    assert.equal(client.requested.length, 2);
  });

  it('spends no extra attempt on a 404, which will never change', async () => {
    const client = new ScriptedClient([reply(404, 'gone')]);
    await assert.rejects(client.fetch('https://example.com/doc'), {
      kind: 'http',
      status: 404,
    });
    assert.equal(client.requested.length, 1);
  });

  it('gives up after the configured attempts and reports the origin status', async () => {
    const client = new ScriptedClient([reply(503), reply(503), reply(503)]);
    await assert.rejects(client.fetch('https://example.com/doc'), {
      kind: 'http',
      status: 503,
    });
    assert.equal(client.requested.length, 3);
  });

  it('never retries a policy refusal', async () => {
    const client = new ScriptedClient([]);
    await assert.rejects(client.fetch('http://user:pw@example.com/doc'), {
      kind: 'policy',
    });
    assert.equal(client.requested.length, 0);
  });

  it('retries within the hop it is on, without replaying earlier redirects', async () => {
    const client = new ScriptedClient([
      reply(302, '', { location: 'https://example.com/final' }),
      reply(503),
      reply(200, 'landed'),
    ]);
    const result = await client.fetch('https://example.com/start');
    assert.equal(result.text, 'landed');
    // The redirect is requested once; only the second hop is attempted twice.
    assert.deepEqual(client.requested, [
      'https://example.com/start',
      'https://example.com/final',
      'https://example.com/final',
    ]);
  });

  it('makes exactly one attempt when retrying is switched off', async () => {
    const client = new ScriptedClient([reply(503)], config({ retries: 0 }));
    await assert.rejects(client.fetch('https://example.com/doc'), { status: 503 });
    assert.equal(client.requested.length, 1);
  });
});

describe('HttpClient pacing', () => {
  // Real delays here, so an ignored Retry-After would show up as a backoff.
  const paced = (overrides = {}) =>
    config({ retryBaseDelayMs: 500, retryMaxDelayMs: 8_000, ...overrides });

  it('waits the interval the origin asked for', async () => {
    const client = new ScriptedClient(
      [reply(429, '', { 'retry-after': '1' }), reply(200, 'ok')],
      paced(),
    );
    await client.fetch('https://example.com/doc');
    assert.deepEqual(client.slept, [1_000]);
  });

  it('caps a hostile Retry-After instead of parking the process', async () => {
    // A day-long interval is either hostile or misconfigured. Either way a
    // research read must not honour it literally.
    const client = new ScriptedClient(
      [reply(503, '', { 'retry-after': '86400' }), reply(200, 'ok')],
      paced(),
    );
    await client.fetch('https://example.com/doc');
    assert.deepEqual(client.slept, [32_000]); // retryMaxDelayMs * 4
  });

  it('backs off exponentially when the origin names no interval', async () => {
    const client = new ScriptedClient([reply(503), reply(503), reply(200, 'ok')], paced());
    await client.fetch('https://example.com/doc');
    assert.equal(client.slept.length, 2);
    const [first = Infinity, second = 0] = client.slept;
    assert.ok(second > first);
  });

  it('refuses a wait that would outlive the call budget', async () => {
    const client = new ScriptedClient(
      [reply(503, '', { 'retry-after': '86400' }), reply(200, 'ok')],
      paced({ fetchBudgetMs: 5_000 }),
    );
    await assert.rejects(client.fetch('https://example.com/doc'), { kind: 'budget' });
    // It fails before sleeping: a caller gains nothing from a wait that was
    // already known to exceed the budget.
    assert.deepEqual(client.slept, []);
    assert.equal(client.requested.length, 1);
  });
});

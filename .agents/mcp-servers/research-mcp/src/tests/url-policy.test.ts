import assert from 'node:assert/strict';
import { describe, it } from 'node:test';
import { authorizeUrl, isPublicAddress, type Resolver } from '../core/url-policy.ts';

const resolvesTo = (...addresses: string[]): Resolver => async () =>
  addresses.map((address) => ({ address, family: address.includes(':') ? 6 : 4 }) as const);

const publicResolver = resolvesTo('93.184.216.34');

describe('authorizeUrl', () => {
  it('allows a public host', async () => {
    const decision = await authorizeUrl('https://example.com/article', publicResolver);
    assert.equal(decision.allowed, true);
  });

  for (const [label, address] of [
    ['loopback', '127.0.0.1'],
    ['loopback alias', '127.16.9.4'],
    ['private 10/8', '10.1.2.3'],
    ['private 172.16/12', '172.20.0.9'],
    ['private 192.168/16', '192.168.1.1'],
    ['cloud metadata', '169.254.169.254'],
    ['carrier-grade NAT', '100.100.0.1'],
    ['multicast', '224.0.0.1'],
    ['reserved', '240.0.0.1'],
    ['this-network', '0.0.0.0'],
  ] as const) {
    it(`rejects a host resolving to ${label}`, async () => {
      const decision = await authorizeUrl('https://intranet.example/x', resolvesTo(address));
      assert.equal(decision.allowed, false);
      if (!decision.allowed) assert.equal(decision.reason.includes(address), true);
    });
  }

  for (const [label, address] of [
    ['IPv6 loopback', '::1'],
    ['unique local', 'fd00::1'],
    ['link-local', 'fe80::1'],
    ['documentation', '2001:db8::1'],
  ] as const) {
    it(`rejects a host resolving to ${label}`, async () => {
      const decision = await authorizeUrl('https://intranet.example/x', resolvesTo(address));
      assert.equal(decision.allowed, false);
    });
  }

  it('rejects an IPv4-mapped IPv6 loopback', async () => {
    // A v6-only table would wave ::ffff:127.0.0.1 straight through.
    assert.equal(isPublicAddress({ address: '::ffff:127.0.0.1', family: 6 }), false);
    assert.equal(isPublicAddress({ address: '::ffff:169.254.169.254', family: 6 }), false);
    assert.equal(isPublicAddress({ address: '::ffff:93.184.216.34', family: 6 }), true);
  });

  it('rejects when any address in a multi-record answer is private', async () => {
    const decision = await authorizeUrl(
      'https://split-horizon.example/x',
      resolvesTo('93.184.216.34', '10.0.0.5'),
    );
    assert.equal(decision.allowed, false);
  });

  // Seams: these catch a wrong DNS-filter classification; they miss what a real
  // DNS filter returns.
  describe('a DNS filter answer', () => {
    const filterReason = (host: string) =>
      `${host} resolves only to 0.0.0.0 or ::, the answer a DNS filter gives for a blocked name`;

    for (const [label, addresses] of [
      ['::, 0.0.0.0', ['::', '0.0.0.0']],
      ['0.0.0.0 alone', ['0.0.0.0']],
    ] as const) {
      it(`names the filter when a name resolves to ${label}`, async () => {
        const decision = await authorizeUrl('https://blocked.example/x', resolvesTo(...addresses));
        assert.deepEqual(decision, { allowed: false, reason: filterReason('blocked.example') });
      });
    }

    for (const [label, other] of [
      ['a private address', '10.0.0.1'],
      ['a public address', '93.184.216.34'],
    ] as const) {
      it(`keeps the non-public reason for 0.0.0.0 with ${label}`, async () => {
        const decision = await authorizeUrl('https://mixed.example/x', resolvesTo('0.0.0.0', other));
        assert.equal(decision.allowed, false);
        if (!decision.allowed) assert.equal(decision.reason.includes('resolves to non-public address'), true);
      });
    }

    for (const [address, url] of [
      ['0.0.0.0', 'http://0.0.0.0/x'],
      ['::', 'http://[::]/x'],
    ] as const) {
      it(`keeps the non-public reason for the literal ${address}, which no DNS lookup answered`, async () => {
        const decision = await authorizeUrl(url, async () => {
          throw new Error('resolver must not be called for a literal');
        });
        assert.equal(decision.allowed, false);
        if (!decision.allowed) {
          assert.equal(decision.reason, `${address} resolves to non-public address ${address}`);
        }
      });
    }
  });

  it('rejects a literal private address without consulting DNS', async () => {
    const decision = await authorizeUrl('http://169.254.169.254/latest/meta-data/', async () => {
      throw new Error('resolver must not be called for a literal');
    });
    assert.equal(decision.allowed, false);
  });

  for (const [label, raw] of [
    ['file scheme', 'file:///etc/passwd'],
    ['gopher scheme', 'gopher://example.com/'],
    ['embedded credentials', 'https://user:pass@example.com/'],
    ['not a url', 'not a url'],
    ['empty', '   '],
  ] as const) {
    it(`rejects ${label}`, async () => {
      const decision = await authorizeUrl(raw, publicResolver);
      assert.equal(decision.allowed, false);
    });
  }

  it('rejects when DNS returns nothing', async () => {
    const decision = await authorizeUrl('https://void.example/', async () => []);
    assert.equal(decision.allowed, false);
  });

  it('rejects a family mismatch between record and literal', () => {
    assert.equal(isPublicAddress({ address: '93.184.216.34', family: 6 }), false);
  });

  it('normalises a trailing-dot hostname', async () => {
    const decision = await authorizeUrl('https://example.com./x', publicResolver);
    assert.equal(decision.allowed, true);
    if (decision.allowed) assert.equal(decision.target.hostname, 'example.com');
  });
});

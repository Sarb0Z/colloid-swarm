import { brotliCompressSync, deflateSync, gzipSync } from 'node:zlib';
import assert from 'node:assert/strict';
import { describe, it } from 'node:test';
import { decompress, FetchError } from '../core/http-client.ts';

const CAP = 1 << 20; // 1 MiB

describe('decompress', () => {
  for (const [encoding, compress] of [
    ['gzip', gzipSync],
    ['deflate', deflateSync],
    ['br', brotliCompressSync],
  ] as const) {
    it(`round-trips ${encoding} within the cap`, async () => {
      const payload = Buffer.from('hello '.repeat(100));
      assert.equal((await decompress(compress(payload), encoding, CAP)).toString(), payload.toString());
    });
  }

  for (const [encoding, compress] of [
    ['gzip', gzipSync],
    ['deflate', deflateSync],
    ['br', brotliCompressSync],
  ] as const) {
    it(`rejects a ${encoding} bomb that inflates past the cap`, async () => {
      // Highly compressible: the transport's byte cap counts compressed bytes and
      // would wave this through, so the ceiling has to live at decompression.
      const bomb = compress(Buffer.alloc(64 * 1024 * 1024));
      assert.ok(bomb.length < CAP);
      await assert.rejects(decompress(bomb, encoding, CAP), FetchError);
      await assert.rejects(decompress(bomb, encoding, CAP), /exceeds 1048576 bytes/);
    });
  }

  it('classifies a bomb as a size failure, not a network failure', async () => {
    const bomb = gzipSync(Buffer.alloc(64 * 1024 * 1024));
    await assert.rejects(decompress(bomb, 'gzip', CAP), { kind: 'size' });
  });

  it('passes identity and empty encodings through untouched', async () => {
    const raw = Buffer.from('plain');
    assert.equal(await decompress(raw, '', CAP), raw);
    assert.equal(await decompress(raw, 'identity', CAP), raw);
    assert.equal(await decompress(raw, '  IDENTITY  ', CAP), raw);
  });

  it('reports corrupt compressed data as a network failure', async () => {
    await assert.rejects(decompress(Buffer.from('not gzip at all'), 'gzip', CAP), {
      kind: 'network',
    });
  });

  it('returns raw bytes for an encoding it does not implement', async () => {
    const raw = Buffer.from('zstd-ish');
    assert.equal(await decompress(raw, 'zstd', CAP), raw);
  });
});

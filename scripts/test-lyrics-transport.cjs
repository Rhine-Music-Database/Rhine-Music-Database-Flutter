const assert = require('node:assert/strict');
const test = require('node:test');
const { ReadableStream } = require('node:stream/web');
const samples = require('../Qt/tests/fixtures/lyrics-encodings.json');
const { decodeLyrics } = require('../MusicBridge/lyrics-text.cjs');

test('local lyrics preserve all single-encoding fixtures including UTF-32 and legacy encodings', () => {
    for (const sample of samples) {
        const { text } = decodeLyrics(Buffer.from(sample.base64, 'base64'));
        assert.equal(text, sample.text, sample.name);
    }
});

test('local mixed UTF-8 / UTF-32, partial UTF-32 and surrogate scalars are not partial lyrics', () => {
    const text = Buffer.from('[00:01.00]music🎵');
    const le = Buffer.from([0xff, 0xfe, 0, 0]);
    for (const bytes of [
        Buffer.concat([text, le, Buffer.from([65, 0, 0, 0])]),
        Buffer.concat([text, Buffer.from([0, 0, 0, 65])]),
        Buffer.concat([le, Buffer.from([65, 0, 0, 0]), text]),
        Buffer.concat([le, Buffer.from([65, 0, 0])]),
        Buffer.concat([le, Buffer.from([0, 0xd8, 0, 0])]),
        Buffer.concat([Buffer.from([0xef, 0xbb, 0xbf]), text, Buffer.from([65, 0, 0, 0])]),
    ]) {
        assert.throws(() => decodeLyrics(bytes));
    }
});

async function remote(t, chunks, status = 200, valid = () => true) {
    const { SirenAPI } = await import('../MusicBridge/client/siren.mjs');
    const api = new SirenAPI({});
    api.songDetail = async () => ({ lyricUrl: 'https://file.invalid/song.lrc' });
    const body = new ReadableStream({
        pull(controller) {
            const next = chunks.shift();
            if (!next) {
                controller.close();
            } else if (next instanceof Error) {
                controller.error(next);
            } else {
                controller.enqueue(next);
            }
        },
    });
    t.mock.method(globalThis, 'fetch', async () => new Response(body, { status }));
    return api.lyrics({ id: 'track' }, valid);
}

test('UTF-8 split across chunks keeps emoji, CR-only lines and JSON as literal text', async (t) => {
    const json = '{"text":"not metadata","lines":[1,null]}';
    const bytes = Buffer.from(`[00:00.00]LR🎤👩🏽‍🚀\r[00:01.00]${json}\r\n[00:02.00]ASCII`);
    const doc = await remote(
        t,
        Array.from(bytes, (byte) => Uint8Array.of(byte)),
    );
    assert.deepEqual(
        doc.lines.map((row) => row.text),
        ['LR🎤👩🏽‍🚀', json, 'ASCII'],
    );
    assert.deepEqual(
        doc.lines.map((row) => row.startMs),
        [0, 1000, 2000],
    );
});

const prefix = Buffer.from('[00:01.00]already looks complete');
test('network failure after a complete lyric line does not return the prefix', async (t) => {
    await assert.rejects(remote(t, [prefix, new Error('stream ended')]), /stream ended/);
});

test('partial-content response cannot replace a complete timeline', async (t) => {
    await assert.rejects(remote(t, [prefix], 206), /HTTP 206/);
});

test('truncated UTF-8 is rejected at the end of the stream', async (t) => {
    await assert.rejects(remote(t, [prefix, Buffer.from([0xf0, 0x9f])]), TypeError);
});

test('a new track invalidates the old stream before its next chunk', async (t) => {
    let reads = 0;
    await assert.rejects(
        remote(t, [prefix, prefix], 200, () => ++reads < 3),
        /Stale operation/,
    );
});

test('UTF-32 padding after a valid line invalidates the entire response', async (t) => {
    await assert.rejects(remote(t, [prefix, Buffer.from([65, 0, 0, 0])]), /无效或过大/);
});

test('oversized lyric stream stops before reading an unbounded response', async (t) => {
    await assert.rejects(remote(t, [prefix, Buffer.alloc(3000004, 97)]), /过大/);
});

test('lyric UTF-16 code-unit limit accepts limit-1, limit, BOM+limit and rejects limit+1 consistently', async (t) => {
    const header = '[00:00.00]a\n[00:01.00]';
    const bom = Buffer.from([0xef, 0xbb, 0xbf]);

    const limitMinusOne = header + 'a'.repeat(1000000 - header.length - 1);
    const atLimitAscii = header + 'a'.repeat(1000000 - header.length);
    const overLimitAscii = header + 'a'.repeat(1000000 - header.length + 1);
    assert.equal(limitMinusOne.length, 999999);
    assert.equal(atLimitAscii.length, 1000000);
    assert.equal(overLimitAscii.length, 1000001);

    assert.ok(await remote(t, [Buffer.from(limitMinusOne, 'utf8')]));
    assert.ok(await remote(t, [Buffer.from(atLimitAscii, 'utf8')]));
    await assert.rejects(remote(t, [Buffer.from(overLimitAscii, 'utf8')]), /过大/);

    // 3-byte CJK chars at exact 1,000,000 UTF-16 code units + 3-byte UTF-8 BOM (3,000,003 bytes max).
    const cjkPrefix = '[00:00.00]甲\n[00:01.00]';
    const cjkFillCount = 1000000 - cjkPrefix.length;
    const atLimitCjk = cjkPrefix + '词'.repeat(cjkFillCount);
    const overLimitCjk = atLimitCjk + '词';
    assert.ok(await remote(t, [bom, Buffer.from(atLimitCjk, 'utf8')]));
    await assert.rejects(remote(t, [bom, Buffer.from(overLimitCjk, 'utf8')]), /过大/);

    // Multi-byte supplementary emoji (2 UTF-16 code units / 4 UTF-8 bytes each).
    const emojiHeader = '[00:00.00]a\n[00:01.00]'; // 22 UTF-16 code units (even)
    const emojiAtLimit = emojiHeader + '🎵'.repeat((1000000 - emojiHeader.length) / 2);
    assert.equal(emojiAtLimit.length, 1000000);
    assert.ok(await remote(t, [Buffer.from(emojiAtLimit, 'utf8')]));
    await assert.rejects(remote(t, [Buffer.from(emojiAtLimit + 'a', 'utf8')]), /过大/);
});

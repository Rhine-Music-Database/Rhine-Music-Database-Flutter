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
    assert.equal(await remote(t, [prefix], 206), null);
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
    assert.equal(await remote(t, [prefix, Buffer.from([65, 0, 0, 0])]), null);
});

test('oversized lyric stream stops before reading an unbounded response', async (t) => {
    assert.equal(await remote(t, [prefix, Buffer.alloc(3000004, 97)]), null);
});

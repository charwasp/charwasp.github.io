const { test } = require('node:test');
const assert = require('node:assert/strict');
const { readFileSync } = require('node:fs');
const { runInNewContext } = require('node:vm');
const { webcrypto } = require('node:crypto');
const window = {};
runInNewContext(readFileSync('public/js/audio.js', 'utf8'), {
	window, crypto: webcrypto, TextDecoder, Uint8Array, DataView, BigInt, atob
});

async function fixture() {
	const c = { magic: 'TEST', version: 9, key_id: 2, asset_id: 7, header_size: 80,
		chunk_size: 8, tag_size: 16, nonce_offset: 48, nonce_size: 8 };
	const plaintext = new TextEncoder().encode('a multi-chunk example');
	const rawKey = webcrypto.getRandomValues(new Uint8Array(32));
	c.key = Buffer.from(rawKey).toString('base64');
	const key = await webcrypto.subtle.importKey('raw', rawKey, 'AES-GCM', false, ['encrypt']);
	const count = Math.ceil(plaintext.length / c.chunk_size);
	const raw = new Uint8Array(c.header_size + plaintext.length + count * c.tag_size);
	const header = raw.subarray(0, c.header_size);
	header.set(new TextEncoder().encode(c.magic));
	const view = new DataView(raw.buffer);
	view.setUint16(4, c.version, true);
	view.setUint32(8, c.header_size, true);
	view.setUint32(12, c.key_id, true);
	view.setBigUint64(16, BigInt(c.asset_id), true);
	view.setUint32(24, c.chunk_size, true);
	view.setBigUint64(28, BigInt(plaintext.length), true);
	view.setUint32(36, count, true);
	webcrypto.getRandomValues(header.subarray(c.nonce_offset, c.nonce_offset + c.nonce_size));
	let inputOffset = 0, outputOffset = c.header_size;
	for (let i = 0; i < count; i++) {
		const chunk = plaintext.slice(inputOffset, inputOffset + c.chunk_size);
		const nonce = new Uint8Array(c.nonce_size + 4);
		nonce.set(header.subarray(c.nonce_offset, c.nonce_offset + c.nonce_size));
		new DataView(nonce.buffer).setUint32(c.nonce_size, i);
		const aad = new Uint8Array(c.header_size + 8);
		aad.set(header);
		const a = new DataView(aad.buffer);
		a.setUint32(c.header_size, i);
		a.setUint32(c.header_size + 4, chunk.length);
		const encrypted = await webcrypto.subtle.encrypt({ name: 'AES-GCM', iv: nonce, additionalData: aad, tagLength: c.tag_size * 8 }, key, chunk);
		raw.set(new Uint8Array(encrypted), outputOffset);
		inputOffset += chunk.length;
		outputOffset += encrypted.byteLength;
	}
	return { raw: raw.buffer, plaintext, descriptor: { size: raw.length, plainSize: plaintext.length, encryption: c } };
}

test('authenticated audio conversion handles several chunks and a partial final chunk', async () => {
	const { raw, plaintext, descriptor } = await fixture();
	assert.deepEqual(Buffer.from(await window.CharWasPAudio.convert(raw, descriptor)), Buffer.from(plaintext));
});
test('corrupt tags and truncated files are rejected', async () => {
	const { raw, descriptor } = await fixture();
	const damaged = raw.slice(0);
	new Uint8Array(damaged)[damaged.byteLength - 1] ^= 1;
	await assert.rejects(window.CharWasPAudio.convert(damaged, descriptor));
	await assert.rejects(window.CharWasPAudio.convert(raw.slice(0, -1), descriptor));
});
test('asset identity is authenticated and checked against the descriptor', async () => {
	const { raw, descriptor } = await fixture();
	descriptor.encryption.asset_id++;
	await assert.rejects(window.CharWasPAudio.convert(raw, descriptor));
});
test('conventional preview audio passes through unchanged', async () => {
	const raw = new ArrayBuffer(4);
	assert.equal(await window.CharWasPAudio.convert(raw, {}), raw);
});

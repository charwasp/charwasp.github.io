// Decryption parameters and per-asset keys arrive in generated descriptors.
window.CharWasPAudio = (() => {
	async function convert(raw, descriptor) {
		const c = descriptor.encryption;
		if (!c) return raw;
		const view = new DataView(raw);
		const header = new Uint8Array(raw, 0, c.header_size);
		if (new TextDecoder().decode(header.subarray(0, 4)) !== c.magic ||
			view.getUint16(4, true) !== c.version || view.getUint16(6, true) !== 0 ||
			view.getUint32(8, true) !== c.header_size || view.getUint32(12, true) !== c.key_id ||
			view.getBigUint64(16, true) !== BigInt(c.asset_id) || view.getUint32(24, true) !== c.chunk_size ||
			view.getBigUint64(28, true) !== BigInt(descriptor.plainSize)) {
			throw new Error('Invalid audio header');
		}
		const count = Math.ceil(descriptor.plainSize / c.chunk_size);
		if (view.getUint32(36, true) !== count || raw.byteLength !== c.header_size + descriptor.plainSize + count * c.tag_size) {
			throw new Error('Invalid audio length');
		}
		const key = await crypto.subtle.importKey('raw', Uint8Array.from(atob(c.key), x => x.charCodeAt(0)), 'AES-GCM', false, ['decrypt']);
		const output = new Uint8Array(descriptor.plainSize);
		let inputOffset = c.header_size;
		for (let i = 0, offset = 0; i < count; i++) {
			const size = Math.min(c.chunk_size, output.length - offset);
			const nonce = new Uint8Array(c.nonce_size + 4);
			nonce.set(header.subarray(c.nonce_offset, c.nonce_offset + c.nonce_size));
			new DataView(nonce.buffer).setUint32(c.nonce_size, i);
			const aad = new Uint8Array(c.header_size + 8);
			aad.set(header);
			const aadView = new DataView(aad.buffer);
			aadView.setUint32(c.header_size, i);
			aadView.setUint32(c.header_size + 4, size);
			const decoded = await crypto.subtle.decrypt({ name: 'AES-GCM', iv: nonce, additionalData: aad, tagLength: c.tag_size * 8 }, key, raw.slice(inputOffset, inputOffset + size + c.tag_size));
			output.set(new Uint8Array(decoded), offset);
			offset += size;
			inputOffset += size + c.tag_size;
		}
		return output.buffer;
	}

	async function load(url, onProgress = () => {}, signal) {
		const metadata = await fetch(url, { signal });
		if (!metadata.ok) throw new Error('Audio information could not be loaded');
		const descriptor = await metadata.json();
		const response = await fetch(`https://api.cors.lol/?url=${encodeURIComponent(descriptor.url)}`, { signal });
		if (!response.ok) throw new Error('Audio download failed');
		const reader = response.body.getReader();
		const chunks = [];
		let received = 0;
		while (true) {
			const { done, value } = await reader.read();
			if (done) break;
			chunks.push(value);
			received += value.byteLength;
			onProgress(descriptor.size ? Math.min(received / descriptor.size, 1) : 0);
		}
		if (received !== descriptor.size) throw new Error('Incomplete audio download');
		const raw = new Uint8Array(received);
		let offset = 0;
		for (const chunk of chunks) { raw.set(chunk, offset); offset += chunk.byteLength; }
		return convert(raw.buffer, descriptor);
	}
	return { convert, load };
})();

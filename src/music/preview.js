const context = new AudioContext();
const cache = new Map();
let active, source, request = 0, controller, startedAt = 0, duration = 0;

window.addEventListener('DOMContentLoaded', () => {
	const globalButton = document.getElementById('global-preview-button');
	function stop() {
		request++;
		controller?.abort();
		if (source) { source.stop(); source.disconnect(); source = null; }
		if (active) {
			active.classList.remove('playing');
			active.style.setProperty('--progress', '0deg');
			active.removeAttribute('aria-busy');
			active.setAttribute('aria-pressed', 'false');
		}
		active = null;
		globalButton.classList.remove('playing');
	}
	async function play(button) {
		const previous = active;
		stop();
		if (previous === button) return;
		active = button;
		const current = request;
		controller = new AbortController();
		button.setAttribute('aria-busy', 'true');
		try {
			await context.resume();
			let buffer = cache.get(button.dataset.url);
			if (!buffer) {
				const bytes = await CharWasPAudio.load(button.dataset.url, value => {
					if (current === request) button.style.setProperty('--download', `${value * 360}deg`);
				}, controller.signal);
				buffer = await context.decodeAudioData(bytes);
				cache.set(button.dataset.url, buffer);
			}
			if (current !== request) return;
			source = context.createBufferSource();
			source.loop = true;
			source.buffer = buffer;
			source.connect(context.destination);
			source.start();
			startedAt = context.currentTime;
			duration = buffer.duration;
			button.classList.add('playing');
			button.setAttribute('aria-pressed', 'true');
			globalButton.classList.add('playing');
		} catch (error) {
			if (current === request) {
				stop();
				button.title = 'Unable to load preview. Try again.';
				button.style.setProperty('--download', '0deg');
			}
		} finally {
			if (current === request) button.removeAttribute('aria-busy');
		}
	}
	globalButton.addEventListener('click', stop);
	for (const button of document.getElementsByClassName('preview-button')) {
		button.addEventListener('click', event => { play(event.currentTarget); });
	}
	function update() {
		if (source) active.style.setProperty('--progress', `${((context.currentTime - startedAt) / duration % 1) * 360}deg`);
		requestAnimationFrame(update);
	}
	update();
});

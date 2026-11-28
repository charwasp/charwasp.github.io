import './audio.js';

const context = new AudioContext();
const gain = context.createGain();
gain.connect(context.destination);
const cache = new Map();
let source, selection = 0, controller, loading, audio, bytes, objectURL;
let progress = 0, startTime = 0, playing = false, seeking = false;
const playButton = document.getElementById('play-button');
const progressBar = document.getElementById('progress-bar');
const progressText = document.getElementById('progress-text');
const loop = document.getElementById('loop-checkbox');
const selector = document.getElementById('bgm-select');
const downloadButton = document.getElementById('download-bgm');
let url = document.getElementById('bgm').dataset.url;

function stopSource() {
	if (!source) return;
	source.onended = null;
	source.stop();
	source.disconnect();
	source = null;
}

function showPlaying(value) {
	playing = value;
	playButton.classList.toggle('playing', value);
	playButton.setAttribute('aria-label', value ? 'Pause BGM' : 'Play BGM');
}

async function load() {
	if (audio) return;
	if (loading) return loading;
	const current = selection;
	const currentURL = url;
	controller = new AbortController();
	playButton.setAttribute('aria-busy', 'true');
	loading = (async () => {
		try {
			let item = cache.get(currentURL);
			if (!item) {
				const data = await CharWasPAudio.load(currentURL, value => {
					if (current === selection) playButton.style.setProperty('--download', `${value * 360}deg`);
				}, controller.signal);
				const buffer = await context.decodeAudioData(data.slice(0));
				item = { bytes: data, audio: buffer };
				cache.set(currentURL, item);
			}
			if (current !== selection) return;
			({ bytes, audio } = item);
		} catch (error) {
			if (current === selection && error.name !== 'AbortError') {
				progressText.textContent = 'Unable to load audio. Try again.';
				playButton.style.setProperty('--download', '0deg');
			}
			throw error;
		}
	})().finally(() => {
		if (current === selection) {
			loading = null;
			playButton.removeAttribute('aria-busy');
		}
	});
	return loading;
}

function play() {
	stopSource();
	const node = context.createBufferSource();
	node.buffer = audio;
	node.loop = loop.checked;
	node.connect(gain);
	node.onended = () => {
		if (source !== node) return;
		node.disconnect();
		source = null;
		progress = 0;
		showPlaying(false);
	};
	source = node;
	node.start(0, Math.min(progress * audio.duration, Math.max(0, audio.duration - 0.001)));
	startTime = context.currentTime - progress * audio.duration;
	showPlaying(true);
}

async function playOrPause() {
	if (playing) {
		progress = (context.currentTime - startTime) / audio.duration;
		progress -= Math.floor(progress);
		stopSource();
		showPlaying(false);
		return;
	}
	if (loading) return;
	const current = selection;
	try {
		await context.resume();
		await load();
		if (current === selection && audio) play();
	} catch { /* load() presents retry feedback. */ }
}

function time(seconds) {
	const millis = Math.floor(seconds * 1000);
	return `${Math.floor(millis / 60000)}:${String(Math.floor(millis / 1000) % 60).padStart(2, '0')}.${String(millis % 1000).padStart(3, '0')}`;
}
function update() {
	if (source && !seeking) {
		progress = (context.currentTime - startTime) / audio.duration;
		progress -= Math.floor(progress);
	}
	progressBar.style.setProperty('--progress', `${progress * 100}%`);
	if (audio) progressText.textContent = `${time(progress * audio.duration)} / ${time(audio.duration)}`;
	requestAnimationFrame(update);
}
function seek(event) {
	if (!seeking) return;
	const { x, width } = progressBar.getBoundingClientRect();
	progress = Math.max(0, Math.min(1, (event.clientX - x) / width));
}
progressBar.addEventListener('pointerdown', event => {
	if (!audio) return;
	seeking = true;
	progressBar.setPointerCapture(event.pointerId);
	stopSource();
	seek(event);
});
progressBar.addEventListener('pointermove', seek);
function finishSeek() {
	if (!seeking) return;
	seeking = false;
	if (playing) play();
}
progressBar.addEventListener('pointerup', finishSeek);
progressBar.addEventListener('pointercancel', finishSeek);
playButton.addEventListener('click', playOrPause);
loop.addEventListener('change', () => { if (source) source.loop = loop.checked; });
document.getElementById('volume-range').addEventListener('input', event => { gain.gain.value = Number(event.target.value); });
selector?.addEventListener('change', () => {
	selection++;
	controller?.abort();
	stopSource();
	showPlaying(false);
	url = selector.value;
	loading = null;
	audio = bytes = null;
	progress = 0;
	seeking = false;
	playButton.removeAttribute('aria-busy');
	playButton.style.setProperty('--download', '0deg');
	progressText.textContent = '0:00.000 / 0:00.000';
	if (objectURL) URL.revokeObjectURL(objectURL);
	objectURL = null;
});
downloadButton.addEventListener('click', async () => {
	const current = selection;
	downloadButton.disabled = true;
	try {
		await load();
		if (current !== selection || !bytes) return;
		objectURL ??= URL.createObjectURL(new Blob([bytes], { type: 'audio/ogg' }));
		const link = document.createElement('a');
		link.href = objectURL;
		const variant = selector ? ` (${selector.selectedOptions[0].textContent})` : '';
		link.download = (document.getElementById('title').textContent.trim() + variant).replace(/[\/<>:"\\|?*\x00-\x1f]/g, '-').replace(/[.\s]+$/, '') + '.ogg';
		document.body.appendChild(link);
		link.click();
		link.remove();
	} catch { /* load() presents retry feedback. */ }
	finally { downloadButton.disabled = false; }
});
update();

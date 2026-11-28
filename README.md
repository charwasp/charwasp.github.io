# charwasp.github.io

## Build

Install Ruby dependencies with `bundle install` and Python dependencies with
`python3 -m pip install -r requirements.txt`, then run `bundle exec rake`.
Use a Python virtual environment locally; set `PYTHON` to its interpreter if needed.
The generator loads the ignored `.env` file automatically.
`bundle exec rake serve` serves the generated site on port 3134.

Copy the variable names from `.env.example`. Configure the manifest URL and the
site URL, the three hex-encoded wrapping keys (`CHARWASP_DATABASE_KEY`,
`CHARWASP_NOTE_KEY`, `CHARWASP_AUDIO_KEY`), and `CHARWASP_PROTOCOL` from the current
client. The latter is a JSON object containing:

- `filename`: the filename alphabet and permutation/mask offsets and steps.
- `password`: the GCM nonce and tag lengths.
- `note`: envelope/payload signatures, versions, sizes, nonce positions, key
  derivation labels, and the mapping of event IDs to semantic note names.
- `audio`: container signature, version, header/chunk/tag sizes, nonce position
  and size, and the key derivation label.
- `unknown`: the exceptional unlock's music ID and tap count.
- `charter` and `comments`: chart export metadata.

Use GitHub Actions secrets with those same variable names. The workflow installs
SQLCipher support and passes the secrets to the build. Root keys are used only
at build time; generated audio descriptors contain the derived key for an
individual asset so browsers can authenticate and convert it to Ogg Vorbis.
Generated data, downloaded assets, and extracted client information belong only
in ignored directories. Never commit upstream identifiers, hosts, keys, or
extracted constants, including encoded copies or test fixtures.

The reader supports the latest upstream protocol. The CWP writer emits version 2
charts and music files, including continuous chains and per-chart audio sources.
The corresponding reader and format documentation live in the sibling
`chart-object` project.

Run protocol and browser-independent audio tests with `bundle exec rake test`.

## License

AGPL-3.0-or-later.

The font `public/assets/LightNovelPOPv2.otf` was created by Flop Design,
which allows using the font for free.

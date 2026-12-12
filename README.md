# Calliope

Calliope, muse of epic poetry, "beautiful voice". A reader for when you own the PDF **and** the audiobook. One screen:
the book in the middle, the narrator in a sidebar, and the two stay in step.
Nothing leaves your machine.

- Press play and the narrated sentence is washed in the PDF, the current word marked,
  and the page follows along.
- Select a word (a sentence on a phone) to preview a passage silently. Choose
  **Listen from here** to move the narrator and start playback.
- Scroll off on your own while it plays and the sidebar notices: **Play from here**
  or **Back to narrator**. Same when paused: read ahead, then play from where you are.
- Library and Search stay in the top bar in Read, Listen, and Both modes.
- Search the book (`/`) or enter a timestamp. Arrow keys select a result;
  **Open passage** previews it silently, and **Listen from here** starts audio.
- Read mode pauses audio. Starting audio from Read switches to Both so the
  player is visible.
- On a phone the sidebar becomes a bottom sheet; swipe up for the full player.

## Run it

```sh
./serve.sh            # serves on http://localhost:8765 and opens it
```

Books can be served from a `books/` folder listed in `books.json` (see `books.example.json`);
both are git-ignored, so your books stay on your machine. Locally, *Reality Is Broken* is there: `books/reality-is-broken/` holds the PDF, the 165 CD tracks
stitched into one `reality-is-broken-book.mp3` (ffmpeg concat, no re-encode), and its transcript.
Click the cover, or go straight to `http://localhost:8765/?book=reality`.

To add another book, drop its files in a `books/<name>/` folder and add an entry
to `books.json` (fields: title, author, cover, pdf, audio (list), words).

You can also drag a PDF plus its audio files onto the page, choose
**Library → Add your own book**, or
open a served folder directly by URL:

```
http://localhost:8765/?pdf=sample/sample.pdf&audio=sample/sample.mp3&words=sample/sample.words.json
```

Imported books are kept in the browser's IndexedDB and listed in Library.
The shelf shows saved audio time and reading page. Reading and audio positions
are saved separately, along with mode, speed, and sync marks. Reopening a book
restores its position paused. Browser storage can be evicted, so keep the originals.

**A place survives a re-hosted file name.** Saved places are keyed by the PDF's file
name and byte size. Re-uploading to Vercel Blob adds a random suffix to the name, which
used to orphan the old place. On open, if the book has no real progress of its own (under
30 s), Calliope looks for another saved place with the same byte size and the same name
once the Blob suffix is stripped, and picks up the furthest one with a "Picked up where
you left off" notice (and **Start from the beginning**). Old keys are never deleted. If the
book already has progress, only its "furthest" mark is raised, so the existing
**Go to furthest** notice offers the jump. A shelf entry in your private `books.json` can
carry a `place` (`{"time": seconds, "far": seconds, "speed": 2}`) as a seed for a browser
that has never saved anything; leave it out of `books.public.json`.

Opening another book prepares its PDF and transcript before replacing the
current book. **Cancel opening** returns to the previous book; failures show a
persistent error with retry. Served audio streams by URL instead of being copied
into JavaScript memory. A transcript must contain a nonempty `words` array with
string `w` and ordered numeric `s` timestamps.

## Getting accurate sync

Out of the box, without a transcript, the app maps your place *proportionally*
(word 40% through the book ≈ 40% through the audio). That is rough. Two ways to
make it exact:

1. **Transcribe once with whisper.cpp** (recommended; fully local):

   ```sh
   ./transcribe.sh mybook.words.json audio/*.mp3
   ```

   It converts the audio with ffmpeg, runs `whisper-cli` with word-level
   timestamps, and writes one JSON with every spoken word on a global timeline.
   Pick that file as the "Transcript" when opening the book. The app then
   aligns transcript words to the PDF's words in the browser (unique 4-gram
   matches, longest-increasing-subsequence to keep it monotonic, then densified),
   which gives sentence-accurate switching. Expect roughly real-time speed with
   the small.en model on Apple Silicon, so a 10-hour book is a long lunch.
   Set `MODEL=/path/to/ggml-*.bin` to pick a different model.

2. **Mark it by hand.** Press 📍 (**Fix alignment**). The
   audio plays and the book appears; click the word the narrator is on
   (tap the sentence on a phone). Cancel restores the previous mode and whether
   audio was playing.
   Each mark is a sync anchor and the mapping is interpolated between them. A
   handful of marks per chapter is usually enough. Marks are saved per book.

## Controls

| Key | Action |
|---|---|
| `Space` | play / pause |
| `←` / `→` | skip 15 s |
| `Enter` | back to the narrator |
| `/` | open Search; `↑` / `↓` select hits, `Enter` previews a passage, `Esc` closes |
| select a word or sentence | preview a passage without moving audio |
| Listen from here | seek to the selected passage and play |
| focus the audio timeline | `←` / `→` seek 15 s; `Home` / `End` seek to its ends |
| 📍 | fix the sync: click the word the narrator is on |
| 🔗 or `C` | copy a link to this moment (`?book=reality&t=1h15m30s`) |

## Hosted

Live at **https://calliope-reader.vercel.app** (source: https://github.com/jonbell-lot23/calliope).
The app is a static site with no build step. The hosted shelf shows the sample book; hidden entries
in `books.public.json` (media on Vercel Blob, streamed) unlock with `?book=<slug>` and are
then remembered on that device. A link with `&t=` opens at that time; if that isn't where you
were, the sidebar offers **Take me back**, and your old spot is in Recent places too. Otherwise:
drag your PDF and audio onto the page and they are cached in your browser only.

## Files

- `index.html` — reader UI and media behavior (pdf.js from cdnjs, no build step)
- `reader-core.mjs` — cancellation, resume compatibility, saved-place aliasing, and transcript validation
- `transcribe.sh` — whisper.cpp → `*.words.json`
- `serve.sh`, `serve.py` — tiny static server (pdf.js needs http, not file://). `serve.py` answers HTTP Range requests, which a browser needs to seek inside a long MP3; `python3 -m http.server` does not, so resuming at 6 h in silently lands at 0:00. Binds to loopback; `BIND=0.0.0.0 ./serve.sh` for a phone on the same network.
- `books.json`, `books/` — the shelf and the books on it
- `sample/` — a short generated sample book
- `tests/core.test.mjs` — dependency-free regression checks
- `tests/serve.py` — loopback-only manual browser fixture server

## Verify changes

```sh
node --test tests/core.test.mjs
python3 tests/serve.py
```

Open `http://127.0.0.1:8766/checks/` for the short sample, a slow PDF for
cancellation, a missing PDF, and a malformed transcript. `/` serves the ordinary
local shelf. The fixture server only reads static files; it has no upload or
processing endpoint. Check phone portrait and short landscape layouts, silent
passage previews, explicit listening, repair/cancel, errors, and paused resume.
Physical iOS playback and browser storage eviction need device checks as well.

## Prior art

Amazon's Whispersync / Audible "Read & Listen" do this for books bought from
Amazon. Storyteller (open source, EPUB-only) and Spokt (iOS, closed) do it for
your own files. None of them is a lightweight local app that takes a PDF and
MP3s, hence this.

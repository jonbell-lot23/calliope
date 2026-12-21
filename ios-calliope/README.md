# Calliope for iPhone and iPad

Native SwiftUI + PDFKit + AVFoundation app. Offline, local-only, no accounts. The web app at
calliope-reader.vercel.app is untouched.

## Build

```
brew install xcodegen      # once
cd ios-calliope
xcodegen generate          # project.yml → Calliope.xcodeproj
open Calliope.xcodeproj    # pick your team under Signing, run on a device
```

Tests: `xcodebuild -scheme Calliope -destination 'platform=iOS Simulator,name=iPhone 17 Pro' test`

## Getting a book onto the phone

AirDrop or copy the book's files into Files, then **+** in Calliope and select them together:
the PDF, the MP3/M4A (one or many tracks), and the `.words.json` from `transcribe.sh`.
Calliope copies them into its own storage, so the originals can be deleted.

## What's in

- Library: search, Continue, covers from page 1, details, remove (kept 7 days in Recently Removed).
- Import: Files picker, security-scoped copy into staging, SHA-256, PDF/audio/JSON checks off the
  main thread, review screen (edit title/author, reorder tracks, confirm same edition), atomic commit,
  crash recovery on next launch, duplicate detection.
- Reader: Read / Listen / Both. Read pauses; changing mode never seeks or plays. Tap a word for a
  silent preview with Read here / Listen here. Scrolling disengages follow; "Back to narrator" re-centres
  without seeking. Reading place and narrator time are saved separately and every open is paused.
- Text size: **⋯ › Text Size** on iPhone (its own **Aa** button on iPad) makes the reflowed text and the Listen
  passage smaller or larger, 80–200%, on top of the system text size. Tap the percentage to reset. Original PDF pages zoom instead.
- Audio: background playback, Lock Screen / Control Center / headset (play, pause, ±15 s, scrub),
  interruptions and unplugged headphones pause and stay paused, 0.5–2× (changeable mid-playback), sleep timer 15/30/45/60.
- Alignment: the web's 4-gram → LIS → extension algorithm, ported unchanged, over PDFKit tokens.
  Out-of-range or out-of-order timings are quarantined with a warning, not fatal.
- Fix sync: "The narrator is on this word now" sets a reversible constant offset (reset in ⋯).
- Search: text search with silent previews; typing a time ("1:15:00", "75m") moves the narrator.

## Not yet

Bookmarks, reflowed text view, replacing a book's files after import, multi-anchor sync repair,
VoiceOver pass, iPad keyboard shortcuts beyond space, and every physical-device check in the spec
(lock for 30 min, calls, route changes, iCloud Drive imports, storage pressure).

## Calliope for Mac

A second target, `CalliopeMac`, shares the iPhone app's Core, Services, `AppModel` and `ReaderSession`
(UIKit-only bits are behind `#if os(iOS)`) with its own AppKit/SwiftUI views in `CalliopeMac/`.

```
xcodegen generate
xcodebuild -scheme CalliopeMac -destination 'platform=macOS' build
xcodebuild -scheme CalliopeMac -destination 'platform=macOS' test
```

Built for focus:

- **Focus mode** (⇧⌘F, or F): full screen, no sidebar or toolbar, controls fade until the pointer moves,
  and the pointer hides while you read.
- **Spotlight**: in focus mode every paragraph but the one you're on fades back (Reading › Dim Other Paragraphs).
- **Typewriter scrolling**: the paragraph being read or narrated stays on the same line of the screen.
- **Focus sessions** of 15–90 minutes: a quiet countdown in the corner; at the end the narrator pauses,
  a chime plays and you see how far you got.
- Keyboard first: Space play/pause, ←/→ 15 s, ↑/↓ paragraph, Return listen here, Esc close or leave focus,
  B back to narrator, ⌘F search, ⌘1–3 Read/Listen/Both, ⌘= / ⌘- text size, ⌘[ / ⌘] speed.
- Add books with ⌘O or by dropping the PDF, audio and `.words.json` onto the window, or drop a whole book
  folder (also onto the Dock icon). **Import Books from a Folder…** (⇧⌘O) takes a folder of book folders, such
  as this repo's `books/`, and adds every book in it; files are copied, never moved, and books already in the
  library are skipped. Title and author come from the folder's `calliope.json`, else the web reader's
  `books.json`, else the folder name. Your hosted books can be downloaded from the sidebar. Everything lives in
  `~/Library/Application Support/Calliope`.
- The optional private `reading-plan.json` (see `ReadingPlan.swift`) shows at the top of the sidebar when it is
  in that folder, as on the iPhone; it is never part of this repository.

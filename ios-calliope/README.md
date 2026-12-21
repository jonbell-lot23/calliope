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

Built to get you back to reading:

- **Home** opens on the book you're reading: its cover, the page you stopped on with your paragraph marked,
  the chapter, and minutes left in the chapter and the book. Keep reading (Return) eases straight into the
  reader at that paragraph; Home is ⇧⌘H, other books ⌘L.
- **Chapter rail**: a slim strip of chapter ticks at the reader's left edge that opens into titles on hover.
- **Places from your iPhone**: View › Get Places from iPhone copies Calliope's places off a connected phone
  (read-only) and picks up where you left off.
- Keyboard: Space play/pause, ←/→ 15 s, ↑/↓ paragraph, Return listen here, Esc close a preview,
  B back to narrator, ⌘F search, ⌘1–3 Read/Listen/Both, ⌘= / ⌘- text size, ⌘[ / ⌘] speed. The transport bar
  has a sleep timer.
- Add books with ⌘O or by dropping the PDF, audio and `.words.json` onto the window, or drop a whole book
  folder (also onto the Dock icon). **Import Books from a Folder…** (⇧⌘O) takes a folder of book folders, such
  as this repo's `books/`, and adds every book in it; files are copied, never moved, and books already in the
  library are skipped. Title and author come from the folder's `calliope.json`, else the web reader's
  `books.json`, else the folder name. Your hosted books can be downloaded from the library (⌘L). Everything lives in
  `~/Library/Application Support/Calliope`.
- The optional private `reading-plan.json` (see `ReadingPlan.swift`) shows in the library (⌘L) when it is
  in that folder, as on the iPhone; it is never part of this repository.

## Sync

Places (with the furthest place) and reading sessions sync through iCloud Drive (container
`iCloud.com.lot23.calliope`): each device writes only `Sync/places/<device>.json` and
`Sync/activity/<device>/YYYY-MM.jsonl`, and reads everyone else's. See `Core/CloudPlaces.swift` for the merge rules.

The iPhone copy installed before sync existed was signed with the team's wildcard profile, whose App ID prefix
is the legacy `77RP6FCMA6`; Xcode's explicit App ID for `com.lot23.calliope` has prefix `P53TP5M578`, and iOS
won't update an app whose application-identifier changes. Until the explicit App ID uses the old prefix,
`scripts/install-phone.sh <device>` installs over it with the wildcard profile (data kept, iCloud off on the phone).
To turn iCloud on for the phone: in the developer portal, remove the `com.lot23.calliope` App ID and register it
again choosing App ID Prefix `77RP6FCMA6`, with iCloud (CloudKit/Documents) and the `iCloud.com.lot23.calliope`
container; then build normally with automatic signing.

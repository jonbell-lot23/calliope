# Calliope: making money and getting into the App Store

Written overnight, 24 Oct 2026. A plan, not a decision. Nothing here is built yet.
Prices and competitor details marked *(unverified)* come from memory, not a fresh check of the App Store.

---

## 1. Who would pay, and why

People who **read and listen to the same book** and want the two to stay in step: readers with
ADHD or dyslexia who use "immersion reading" to stay on the page, language learners, and heavy
audiobook listeners who switch between the car and the couch. Amazon's Whispersync does this only for
Kindle + Audible books. Calliope's promise is the same thing **for books you already own**, offline,
with no account. They'd pay because nothing else does that well on an iPhone, and because the thing it
fixes (losing your place between reading and listening) is a real, felt pain.

## 2. Recommended business model

**Free to try, one-time unlock: $9.99 (NZ$16.99), with Family Sharing.**

- **Free:** the full reader and player, with sync, for **one book at a time** (or the bundled public-domain sample plus one of your own).
- **Calliope Unlimited (one-time):** unlimited books, plus whatever later "pro" features land (bookmarks, iCloud sync of your places).

Why this and not a subscription: Calliope runs entirely on the phone. There's no server, no ongoing
cost per user, so a subscription would be hard to justify to the people it's for, and App Review
expects a subscription to deliver ongoing value (guideline 3.1.2). A one-time unlock matches the
"it's yours, offline" feel. Revisit a subscription only if you add something that costs money every
month (cloud transcription, cross-device sync with a server).

Comparable apps:

| App | What it is | Pricing |
|---|---|---|
| BookPlayer | Audiobook player for your own files | Free, open source, optional tip jar *(unverified)* |
| Prologue | Audiobook player for Plex libraries | Free, with a one-time unlock around $5 *(unverified)* |
| Voice Dream Reader | Text-to-speech reader, accessibility-focused | Moved from paid upfront to a subscription in 2024, around $60/yr; users were very unhappy about it *(unverified)* |
| Speechify | Text-to-speech subscription | About $139/yr *(unverified)* |

Calliope sits between the cheap players and the expensive text-to-speech apps. $9.99 one-time is a fair middle.

## 3. Changes the app needs before it can make money

Size: **S** = a day or less, **M** = a few days, **L** = a week or more.

- [ ] **Remove the hosted catalog** (Reality Is Broken, The Art of Gathering, Why I Write download buttons and `catalog.json`). Those are commercial books on your personal storage. Keep it in a personal build only. **S**
- [ ] **Bundle a public-domain sample book** (for example a LibriVox recording + Project Gutenberg text) so the first launch isn't empty. **S–M**
- [ ] **Make your own books work without a Mac.** Today sync needs a `.words.json` made by `transcribe.sh` on a computer. A paying customer won't have that. Use Apple's on-device speech recognition (`SpeechAnalyzer`, iOS 26+) to make word timings on the phone during import. This is the single biggest piece of work. **L**
- [ ] **EPUB support.** Most DRM-free ebooks are EPUB, not PDF. Without it, most people can't bring their books. **L**
- [ ] **StoreKit 2 unlock:** one non-consumable product, a "Restore purchases" button, Family Sharing on, a gentle limit when adding a second book. **M**
- [ ] **Paywall screen** in the existing paper-and-serif look: what you get, the price, restore, links to terms and privacy. **S**
- [ ] **Onboarding:** one or two screens explaining "bring a book and its audiobook" and where to get DRM-free ones. **M**
- [ ] **Analytics:** keep it at none, or Apple's own App Store Connect analytics only. "No tracking" is a selling point and keeps the privacy label clean. **S** (a decision, not code)
- [ ] **Costs per user:** none if transcription stays on the phone. Cloud transcription (Whisper API etc.) would cost roughly cents per audiobook hour and push you to a subscription. Recommend on-device. *(unverified cost estimate)*
- [ ] **The "Not yet" list in the README** that people will notice in reviews: bookmarks (**M**), VoiceOver pass (**M**, and it matters for this audience), replacing a book's files (**S–M**).

## 4. Getting through App Review

Specific risks for this app:

- [ ] **5.2.1 / 5.2.2 Intellectual property.** The biggest one. The current build downloads copyrighted books from your own server. That must not ship. With it gone, Calliope is a "bring your own files" reader like BookPlayer or Apple Books' PDF support, which Apple approves routinely. Don't link to piracy sites, don't name Audible or Kindle in a way that suggests getting around their protection, and say "DRM-free" in the description.
- [ ] **DRM.** Calliope can't open Audible (.aax) or Kindle files and shouldn't try; breaking DRM would be refused under 5.2 and is illegal in many places. Say plainly in the app and the listing that it works with DRM-free books (Libro.fm, Downpour, publishers' DRM-free editions, public-domain books).
- [ ] **4.2 Minimum functionality.** Fine as long as the first launch shows something working (the sample book). An empty library with a "+" button is a risk.
- [ ] **2.5.4 Background audio.** Allowed: it's an audiobook player and only plays when asked. Already set up correctly (`UIBackgroundModes: audio`).
- [ ] **2.1 App completeness.** Reviewers will test with the sample. Make sure every button works without your files.
- [ ] **3.1.1 In-app purchase.** The unlock must use Apple's in-app purchase, with Restore. No links to buy elsewhere.
- [ ] **5.1 Privacy.** Strong position: no account, no tracking, nothing leaves the phone. Privacy "nutrition label": **Data Not Collected**. `PrivacyInfo.xcprivacy` already exists; check it declares the file-timestamp and UserDefaults APIs the app uses, with the right reasons.
- [ ] **Speech recognition permission** (if on-device transcription is added): needs a clear `NSSpeechRecognitionUsageDescription` and must still work if the person says no.
- [ ] **Privacy policy URL** (required). One short page: "Calliope collects nothing." **S**
- [ ] **Support URL** (required). A simple page or email address. **S**
- [ ] **Age rating:** 4+ (the app has no content of its own; people bring their own books).
- [ ] **Screenshots:** 6.9" iPhone set required; iPad set needed too, because the app runs on iPad. Use the public-domain sample book, never a commercial title or cover. **M**
- [ ] **App icon:** one 1024px icon exists; check it looks good small and in dark/tinted modes. **S**
- [ ] **Name check:** "Calliope" is a common name; search the App Store and trademarks before committing to it. You may need "Calliope: Read & Listen" or similar. **S**
- [ ] **Version number and bundle ID** are already set (`com.lot23.calliope`, 0.1).

## 5. Honest blockers

- **Most people don't have matching ebook + audiobook files they own.** Audible and Kindle (where most people's books live) are locked. The paying audience is real but small: DRM-free buyers, public-domain readers, accessibility users. Expect a niche app, not a big earner.
- **Without on-device transcription it isn't a product.** Today it only works because you can run `transcribe.sh` on a Mac. That step is the moat and the hard part.
- **PDF-only is a weak fit for phones.** The reflowed text view helps, but EPUB is what the DRM-free world uses.
- **The bundled catalog** is fine for you and must never be in a public build.
- **Support load:** "why won't my Audible book open?" will be the most common email. The onboarding and listing have to head that off.

Worth doing as a polished, paid niche app if you'd use it yourself anyway. Not worth doing as a money play on its own.

## 6. First three steps, in order

1. **Decide whether on-device transcription is worth building** (try Apple's speech recognition on one of your audiobooks for an afternoon and see if the timings are good enough). If not, stop here: the app stays a personal tool.
2. **Make a "public" build without the catalog**, with a public-domain sample book, and put it on TestFlight for five friends who read and listen. Watch whether they can get one of their own books in.
3. **Add the StoreKit unlock, privacy and support pages, and screenshots**, then submit, with the description built around "DRM-free books you already own."

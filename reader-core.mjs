// Small state rules shared by the reader and dependency-free regression checks.
export function createLoadGate() {
  let active = null;
  let nextId = 0;
  const current = job => active === job && !job.signal.aborted;
  return {
    begin() {
      active?.controller.abort();
      const controller = new AbortController();
      active = { id: ++nextId, controller, signal: controller.signal };
      return active;
    },
    current,
    check(job) { if (!current(job)) throw new DOMException('Opening cancelled', 'AbortError'); },
    finish(job) { if (!current(job)) return false; active = null; return true; },
    cancel() { active?.controller.abort(); active = null; },
    get busy() { return active !== null; },
  };
}

export function resumePosition(saved, wordCount, duration, timeForWord) {
  const word = i => Math.max(0, Math.min(wordCount - 1, Number.isFinite(i) ? i : 0));
  const narr = word(saved.narr);
  const you = word(saved.you ?? narr);
  let time = Number.isFinite(saved.time) ? saved.time : timeForWord(narr);
  // Preserve old recovery safeguards, without turning new silent reading into an audio seek.
  const legacy = saved.positionVersion !== 2;
  if (legacy && time < 2 && narr > 40) time = timeForWord(narr);
  if (legacy && time < 2 && you > 40) time = timeForWord(you);
  time = Math.max(0, Math.min(Math.max(0, duration - .5), time));
  const far = Math.max(Number.isFinite(saved.far) ? saved.far : 0, time,
    legacy && you > 40 ? timeForWord(you) : 0);
  return { time, you, far: Math.min(duration, far) };
}

export function validateTranscript(value) {
  if (!value || !Array.isArray(value.words) || !value.words.length) throw new Error('The transcript needs a nonempty words list with word timestamps.');
  let last = -1;
  for (const word of value.words) {
    if (typeof word.w !== 'string' || !Number.isFinite(word.s) || word.s < 0 || word.s < last) throw new Error('The transcript has invalid or out-of-order word timestamps.');
    last = word.s;
  }
  if (value.files != null && (!Array.isArray(value.files) || value.files.some(f => typeof f.name !== 'string' || !Number.isFinite(f.duration) || f.duration <= 0))) throw new Error('The transcript has invalid audio track details.');
  return value;
}

// ---- Keeping a place when a book's PDF file name changes ---------------------------------
// A place is saved under 'rl:<pdf file name>:<pdf byte size>'. Hosted copies live in Vercel Blob,
// which puts a random suffix on every upload ('name-<30 random letters/digits>.pdf'), so re-hosting a
// book renames its PDF and the old place looks lost. Same byte size + same name once that suffix is
// removed means the same PDF, so its saved place can follow it. Old keys are never deleted.
const finite = n => Number.isFinite(n) ? n : 0;
const BLOB_SUFFIX = /-(?=[A-Za-z0-9]*\d)(?=[A-Za-z0-9]*[A-Z])[A-Za-z0-9]{24,}$/;

export function placeStem(name) {
  return String(name).replace(/\.pdf$/i, '').replace(BLOB_SUFFIX, '').toLowerCase();
}

export function parsePlaceKey(key) {
  const m = /^rl:(.+):(\d+)$/.exec(String(key));
  return m ? { name: m[1], size: Number(m[2]) } : null;
}

// How far into the audio a saved state ever got (seconds).
export function placeProgress(state) {
  return state && typeof state === 'object' ? Math.max(finite(state.time), finite(state.far)) : 0;
}

// entries: [key, state] pairs (everything saved by the reader). Returns the furthest saved place of the
// same PDF under another file name, or null. `seed` is an optional {time, far?, note?} that a shelf entry
// can carry for a browser that has never held the book (it competes on progress like any other place).
export function findAliasPlace(entries, key, seed = null) {
  const me = parsePlaceKey(key);
  let best = null;
  if (me) {
    const stem = placeStem(me.name);
    for (const [k, state] of entries) {
      if (k === key) continue;
      const p = parsePlaceKey(k);
      if (!p || p.size !== me.size || placeStem(p.name) !== stem) continue;
      const progress = placeProgress(state);
      if (progress > 0 && (!best || progress > best.progress)) best = { key: k, state, progress };
    }
  }
  const seeded = placeProgress(seed);
  if (seeded > 0 && (!best || seeded > best.progress)) best = { key: 'shelf', state: seed, progress: seeded, seed: true };
  return best;
}

// A book that has barely been started adopts the furthest earlier place. A book that already has real
// progress keeps it; the earlier place only raises `far`, which makes the reader offer "Go to furthest".
export const UNSTARTED_SECONDS = 30;
export function adoptPlace(saved, alias) {
  const own = saved && typeof saved === 'object' ? saved : {};
  if (!alias || alias.progress <= placeProgress(own)) return { state: own, adopted: false, from: null };
  if (placeProgress(own) >= UNSTARTED_SECONDS) {
    return { state: { ...own, far: Math.max(finite(own.far), alias.progress) }, adopted: false, from: alias.key };
  }
  const time = finite(alias.state.time) || alias.progress;
  // Word numbers belong to whichever transcript saved them, so the caller derives the reading spot from the time.
  const state = { positionVersion: 2, time, far: Math.max(alias.progress, time), speed: own.speed ?? alias.state.speed,
    manual: own.manual || [], recent: own.recent || [], farSeen: own.farSeen || 0 };
  return { state, adopted: true, from: alias.key };
}

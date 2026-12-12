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

// A boot guard for the page being killed and reloaded by the browser. iOS
// Safari kills the web content process of a page that uses too much memory
// (WebGL buffers, audio) and then reloads it; a page that runs out of memory
// the same way on every load would then crash over and over.
//
// The page keeps a small record in localStorage of where it is: starting
// (`boot`), running (`run`), out of sight (`hidden`), closed normally
// (`closed`, on `pagehide`), or reloading on purpose after its graphics were
// lost (`recovering`, see webgl-recovery.js). A load that finds the record
// still at `boot`, `run` or `recovering` knows the previous page did not end
// normally, and starts in a safe mode for that one load: lighter graphics
// (see main.js). A page killed while hidden (`hidden`) is the browser
// tidying up the background, not a crash, and starts normally.
//
// localStorage (not sessionStorage) because a home-screen app killed by iOS
// comes back as a new session. Storage may be missing or throw (private mode,
// full quota): the guard then never asks for safe mode, and never fails.

export const GUARD_KEY = 'palikkakehys.play.session'

/** A record older than this (ms) says nothing about this load. */
export const STALE_MS = 24 * 60 * 60 * 1000

/** Recovery reloads allowed within `RELOAD_WINDOW_MS` before giving up. */
export const MAX_RELOADS = 2

/** The window (ms) recovery reloads are counted in. */
export const RELOAD_WINDOW_MS = 5 * 60 * 1000

/** How long (ms) a load must run before it counts as started. */
export const STARTED_AFTER_MS = 5000

const ABNORMAL = new Set(['boot', 'run', 'recovering'])

function defaultStorage() {
  try {
    return globalThis.localStorage ?? null
  } catch {
    return null
  }
}

/** The stored record, or null when there is none or it cannot be read. */
export function readRecord(storage = defaultStorage()) {
  try {
    const raw = storage?.getItem(GUARD_KEY)
    if (!raw) return null
    const parsed = JSON.parse(raw)
    return parsed && typeof parsed === 'object' ? parsed : null
  } catch {
    return null
  }
}

/** Store a record. Returns whether it was stored. */
export function writeRecord(record, storage = defaultStorage()) {
  try {
    if (!storage) return false
    storage.setItem(GUARD_KEY, JSON.stringify(record))
    return true
  } catch {
    return false
  }
}

/**
 * Judge the previous page from its record (pure). Returns
 * `{ abnormal, phase, crashes }`: whether it ended without a normal exit,
 * the phase it was in, and how many loads in a row have ended so.
 */
export function judgePrevious(record, now) {
  if (!record || typeof record.phase !== 'string') return { abnormal: false, phase: null, crashes: 0 }
  const at = Number(record.at)
  const fresh = Number.isFinite(at) && now - at >= 0 && now - at < STALE_MS
  const abnormal = fresh && ABNORMAL.has(record.phase)
  const before = Number.isInteger(record.crashes) && record.crashes > 0 ? record.crashes : 0
  return { abnormal, phase: record.phase, crashes: abnormal ? before + 1 : 0 }
}

/**
 * Recovery reload times (ms) still inside the window, and whether one more
 * reload is allowed (pure). Without working storage `allowed` is false: a
 * page that cannot count its reloads must not reload by itself at all.
 */
export function planReload(reloads, now, storageWorks = true) {
  const recent = (Array.isArray(reloads) ? reloads : []).filter(
    (t) => Number.isFinite(t) && now - t >= 0 && now - t < RELOAD_WINDOW_MS,
  )
  return { recent, allowed: storageWorks && recent.length < MAX_RELOADS }
}

/**
 * Start the guard for this load: judge the previous page, then mark this one
 * as starting and follow it (`run` once it has run `STARTED_AFTER_MS`,
 * `hidden` / `run` with its visibility, `closed` on `pagehide`). Returns
 * `{ safeMode, previous, crashes, requestRecoveryReload }`.
 *
 * `requestRecoveryReload()` marks the page as `recovering` (so the next load
 * starts in safe mode) and returns true when a reload is allowed (fewer than
 * `MAX_RELOADS` in `RELOAD_WINDOW_MS`); the caller then reloads.
 */
export function initCrashGuard({
  storage = defaultStorage(),
  now = () => Date.now(),
  win = globalThis,
  doc = globalThis.document,
  timers = globalThis,
  log = console.warn,
} = {}) {
  const previous = readRecord(storage)
  const verdict = judgePrevious(previous, now())
  let record = {
    phase: 'boot',
    at: now(),
    crashes: verdict.crashes,
    reloads: planReload(previous?.reloads, now()).recent,
  }
  const storageWorks = writeRecord(record, storage)

  const set = (phase) => {
    // A reload asked for after lost graphics stays `recovering`: the
    // `pagehide` of that reload must not make it look like a normal exit.
    if (record.phase === 'recovering') return
    record = { ...record, phase, at: now() }
    writeRecord(record, storage)
  }

  if (verdict.abnormal) {
    try {
      log(
        `[brick-play] The previous page did not end normally (it was ${verdict.phase === 'boot' ? 'starting' : verdict.phase === 'recovering' ? 'reloading after lost graphics' : 'running'}): starting in safe mode.`,
      )
    } catch {
      // Logging must not break the boot.
    }
  }

  try {
    timers.setTimeout?.(() => {
      if (record.phase === 'boot') set(doc?.hidden ? 'hidden' : 'run')
    }, STARTED_AFTER_MS)
    doc?.addEventListener?.('visibilitychange', () => {
      if (record.phase === 'boot' && !doc.hidden) return
      set(doc.hidden ? 'hidden' : 'run')
    })
    win?.addEventListener?.('pagehide', () => set('closed'))
    win?.addEventListener?.('pageshow', (event) => {
      // Back from the back/forward cache: the same page runs on.
      if (event?.persisted) set(doc?.hidden ? 'hidden' : 'run')
    })
  } catch {
    // Without the hooks the guard may over-report; it only picks safe mode.
  }

  const requestRecoveryReload = () => {
    const plan = planReload(record.reloads, now(), storageWorks)
    if (!plan.allowed) return false
    record = { ...record, phase: 'recovering', at: now(), reloads: [...plan.recent, now()] }
    return writeRecord(record, storage)
  }

  return { safeMode: verdict.abnormal, previous: verdict.phase, crashes: verdict.crashes, requestRecoveryReload }
}

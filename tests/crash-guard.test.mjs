// The boot guard (crash-guard.js): a load after a page that did not end
// normally (iOS killed it and reloaded it) starts in safe mode, a page that
// closed normally or was killed in the background does not, recovery reloads
// are capped, and broken storage never breaks the boot.

import { test } from 'node:test'
import assert from 'node:assert/strict'
import {
  GUARD_KEY,
  MAX_RELOADS,
  RELOAD_WINDOW_MS,
  STALE_MS,
  STARTED_AFTER_MS,
  initCrashGuard,
  judgePrevious,
  planReload,
  readRecord,
} from '../crash-guard.js'

function memoryStorage(initial = {}) {
  const data = { ...initial }
  return {
    data,
    getItem: (k) => (k in data ? data[k] : null),
    setItem: (k, v) => {
      data[k] = String(v)
    },
    removeItem: (k) => {
      delete data[k]
    },
  }
}

const throwingStorage = {
  getItem() {
    throw new Error('SecurityError')
  },
  setItem() {
    throw new Error('QuotaExceededError')
  },
}

/** A fake window/document/timer set, with a manual clock. */
function page({ storage = memoryStorage(), start = 1_000_000 } = {}) {
  let clock = start
  const listeners = {}
  const on = (target) => (type, fn) => {
    ;(listeners[`${target}:${type}`] ??= []).push(fn)
  }
  const timeouts = []
  const doc = { hidden: false, addEventListener: on('doc') }
  const win = { addEventListener: on('win') }
  const timers = { setTimeout: (fn, ms) => timeouts.push({ fn, at: clock + ms }) }
  const fire = (key, event = {}) => (listeners[key] ?? []).forEach((fn) => fn(event))
  const advance = (ms) => {
    clock += ms
    for (const t of timeouts.splice(0)) {
      if (t.at <= clock) t.fn()
      else timeouts.push(t)
    }
  }
  const logs = []
  const boot = () => initCrashGuard({ storage, now: () => clock, win, doc, timers, log: (m) => logs.push(m) })
  return { storage, doc, fire, advance, boot, logs, now: () => clock }
}

test('a first visit starts normally and marks itself as starting', () => {
  const p = page()
  const guard = p.boot()
  assert.equal(guard.safeMode, false)
  assert.equal(readRecord(p.storage).phase, 'boot')
  p.advance(STARTED_AFTER_MS)
  assert.equal(readRecord(p.storage).phase, 'run')
})

test('a page killed while running (no pagehide) makes the next load safe', () => {
  const p = page()
  p.boot()
  p.advance(STARTED_AFTER_MS + 60_000)
  // iOS kills the content process: no event at all. Safari reloads.
  const next = p.boot()
  assert.equal(next.safeMode, true)
  assert.equal(next.previous, 'run')
  assert.equal(next.crashes, 1)
  assert.equal(p.logs.length, 1)
})

test('a page killed while still starting makes the next load safe', () => {
  const p = page()
  p.boot()
  p.advance(1000)
  const next = p.boot()
  assert.equal(next.safeMode, true)
  assert.equal(next.previous, 'boot')
})

test('safe mode is for one load: a normal exit of the safe load clears it', () => {
  const p = page()
  p.boot()
  assert.equal(p.boot().safeMode, true)
  p.fire('win:pagehide')
  const third = p.boot()
  assert.equal(third.safeMode, false)
  assert.equal(third.crashes, 0)
})

test('crashes in a row are counted', () => {
  const p = page()
  p.boot()
  p.boot()
  assert.equal(p.boot().crashes, 2)
})

test('a normal reload or close (pagehide) is not a crash', () => {
  const p = page()
  p.boot()
  p.advance(STARTED_AFTER_MS)
  p.fire('win:pagehide')
  assert.equal(p.boot().safeMode, false)
})

test('a page killed in the background is not a crash', () => {
  const p = page()
  p.boot()
  p.advance(STARTED_AFTER_MS)
  p.doc.hidden = true
  p.fire('doc:visibilitychange')
  assert.equal(readRecord(p.storage).phase, 'hidden')
  assert.equal(p.boot().safeMode, false)
})

test('coming back into view marks the page running again', () => {
  const p = page()
  p.boot()
  p.doc.hidden = true
  p.fire('doc:visibilitychange')
  p.doc.hidden = false
  p.fire('doc:visibilitychange')
  assert.equal(readRecord(p.storage).phase, 'run')
})

test('a page back from the back/forward cache runs again', () => {
  const p = page()
  p.boot()
  p.fire('win:pagehide')
  p.fire('win:pageshow', { persisted: true })
  assert.equal(readRecord(p.storage).phase, 'run')
})

test('a stale record says nothing', () => {
  assert.equal(judgePrevious({ phase: 'run', at: 0 }, STALE_MS + 1).abnormal, false)
  assert.equal(judgePrevious({ phase: 'run', at: 10 }, 5).abnormal, false)
  assert.equal(judgePrevious({ phase: 'run', at: 0 }, 1000).abnormal, true)
  assert.equal(judgePrevious(null, 1000).abnormal, false)
  assert.equal(judgePrevious({ nonsense: true }, 1000).abnormal, false)
})

test('a garbled record is ignored', () => {
  const storage = memoryStorage({ [GUARD_KEY]: '{not json' })
  const p = page({ storage })
  assert.equal(p.boot().safeMode, false)
  assert.equal(readRecord(storage).phase, 'boot')
})

test('storage that throws never breaks the boot nor asks for safe mode', () => {
  const p = page({ storage: throwingStorage })
  const guard = p.boot()
  assert.equal(guard.safeMode, false)
  // Without storage the reloads cannot be counted: none is allowed.
  assert.equal(guard.requestRecoveryReload(), false)
  assert.equal(page({ storage: null }).boot().safeMode, false)
})

test('a recovery reload is allowed twice in the window, then refused', () => {
  const p = page()
  for (let i = 0; i < MAX_RELOADS; i += 1) {
    const guard = p.boot()
    assert.equal(guard.requestRecoveryReload(), true, `reload ${i + 1}`)
    // The reload's own pagehide must not hide that it was a recovery.
    p.fire('win:pagehide')
    p.advance(10_000)
  }
  const looping = p.boot()
  assert.equal(looping.safeMode, true, 'a load after a recovery reload is safe')
  assert.equal(looping.requestRecoveryReload(), false)
  p.advance(RELOAD_WINDOW_MS)
  assert.equal(p.boot().requestRecoveryReload(), true, 'allowed again once the window has passed')
})

test('planReload keeps only the reloads inside the window', () => {
  const now = RELOAD_WINDOW_MS * 3
  const plan = planReload([0, now - RELOAD_WINDOW_MS, now - 1, 'x', now + 5], now)
  assert.deepEqual(plan.recent, [now - 1])
  assert.equal(plan.allowed, true)
  assert.equal(planReload([now - 2, now - 1], now).allowed, false)
  assert.equal(planReload(undefined, now, false).allowed, false)
})
